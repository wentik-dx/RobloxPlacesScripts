#!/usr/bin/env python3
"""Dermo Chat server (Python standard library only).

Run on your PC:
    python3 server.py                 # 0.0.0.0:9876, dermo_chat.db next to file
    python3 server.py --port 9876 --host 0.0.0.0 --db dermo_chat.db
"""
from __future__ import annotations

import argparse
import json
import os
import re
import socket
import sqlite3
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CHAT_NAME = "Dermo"
VERSION = "26.2"
DEFAULT_PORT = 9876
ONLINE_WINDOW_MS = 30_000
MAX_MESSAGE_LEN = 2000
MAX_GROUP_FRIENDS = 10
MAX_BODY_BYTES = 512 * 1024
MAX_SEARCH_LEN = 120
SEARCH_LIMIT_DEFAULT = 30
TYPING_TTL_MS = 4500
FEATURES = ["reply", "delete", "search", "typing", "emoji", "i18n", "icons"]

REACTION_EMOJIS = [
    "\U0001F44D",
    "\u2764\uFE0F",
    "\U0001F602",
    "\U0001F62E",
    "\U0001F622",
    "\U0001F621",
    "\U0001F525",
    "\U0001F480",
    "\U0001F389",
    "\U0001F440",
    "\U0001F914",
    "\u2705",
]

USERNAME_RE = re.compile(r"^[A-Za-z0-9_]{1,20}$")
MENTION_RE = re.compile(r"@([A-Za-z0-9_]{1,20})")
RESERVED_MENTIONS = {"join", "mytime"}

ROBLOX_TIMEOUT = float(os.environ.get("DERMO_ROBLOX_TIMEOUT", "4"))
ROBLOX_OFFLINE = os.environ.get("DERMO_OFFLINE") == "1"

SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    user_id INTEGER PRIMARY KEY,
    username TEXT NOT NULL,
    display_name TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS sessions (
    token TEXT PRIMARY KEY,
    user_id INTEGER NOT NULL,
    place_id INTEGER DEFAULT 0,
    job_id TEXT DEFAULT '',
    timezone INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL,
    last_seen INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS friends (
    owner_id INTEGER NOT NULL,
    friend_id INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (owner_id, friend_id)
);
CREATE TABLE IF NOT EXISTS groups (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    owner_id INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS group_members (
    group_id TEXT NOT NULL,
    user_id INTEGER NOT NULL,
    joined_at INTEGER NOT NULL,
    PRIMARY KEY (group_id, user_id)
);
CREATE TABLE IF NOT EXISTS messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    channel TEXT NOT NULL,
    author_id INTEGER NOT NULL,
    text TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    edited_at INTEGER,
    meta TEXT NOT NULL DEFAULT '{}',
    mentions TEXT NOT NULL DEFAULT '[]',
    reply_to INTEGER,
    deleted INTEGER NOT NULL DEFAULT 0,
    deleted_at INTEGER
);
CREATE TABLE IF NOT EXISTS reactions (
    message_id INTEGER NOT NULL,
    user_id INTEGER NOT NULL,
    emoji TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (message_id, user_id, emoji)
);
CREATE TABLE IF NOT EXISTS pings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id INTEGER NOT NULL,
    message_id INTEGER NOT NULL,
    channel TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    seen INTEGER NOT NULL DEFAULT 0,
    UNIQUE (message_id, user_id)
);
CREATE TABLE IF NOT EXISTS dm_conversations (
    user_low INTEGER NOT NULL,
    user_high INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    last_message_at INTEGER NOT NULL,
    PRIMARY KEY (user_low, user_high)
);
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    type TEXT NOT NULL,
    channel TEXT,
    payload TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_messages_channel ON messages(channel, id);
CREATE INDEX IF NOT EXISTS idx_pings_user ON pings(user_id, seen);
CREATE INDEX IF NOT EXISTS idx_events_id ON events(id);
CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);
"""


def now_ms() -> int:
    return int(time.time() * 1000)


class ApiError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


class Database:
    def __init__(self, path: str):
        self.path = path
        self.lock = threading.RLock()
        with self.tx() as c:
            c.executescript(SCHEMA)
            self._migrate(c)

    def _migrate(self, c: sqlite3.Connection) -> None:
        cols = {r["name"] for r in c.execute("PRAGMA table_info(messages)").fetchall()}
        if "reply_to" not in cols:
            c.execute("ALTER TABLE messages ADD COLUMN reply_to INTEGER")
        if "deleted" not in cols:
            c.execute("ALTER TABLE messages ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0")
        if "deleted_at" not in cols:
            c.execute("ALTER TABLE messages ADD COLUMN deleted_at INTEGER")

    def _connect(self) -> sqlite3.Connection:
        c = sqlite3.connect(self.path, timeout=10.0)
        c.row_factory = sqlite3.Row
        c.execute("PRAGMA foreign_keys = ON")
        c.execute("PRAGMA journal_mode = WAL")
        return c

    @contextmanager
    def tx(self):
        with self.lock:
            c = self._connect()
            try:
                yield c
                c.commit()
            except Exception:
                c.rollback()
                raise
            finally:
                c.close()

    @contextmanager
    def read(self):
        with self.lock:
            c = self._connect()
            try:
                yield c
            finally:
                c.close()


DB: Database
PROFILE_CACHE: dict = {}
GAME_CACHE: dict = {}
TYPING: dict = {}
TYPING_LOCK = threading.Lock()
CACHE_LOCK = threading.Lock()
PROFILE_TTL_MS = 10 * 60 * 1000
GAME_TTL_MS = 60 * 60 * 1000
def http_json(url: str, method: str = "GET", body=None, timeout: float = None) -> dict:
    if ROBLOX_OFFLINE:
        raise RuntimeError("offline mode")
    data = None
    headers = {
        "User-Agent": "DermoChat/" + VERSION + " (+local)",
        "Accept": "application/json",
    }
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout or ROBLOX_TIMEOUT) as resp:
        raw = resp.read()
    return json.loads(raw.decode("utf-8"))


def user_summary(row) -> dict:
    return {
        "id": int(row["user_id"]),
        "username": row["username"],
        "displayName": row["display_name"],
    }


def get_user(c, uid: int):
    return c.execute("SELECT * FROM users WHERE user_id = ?", (int(uid),)).fetchone()


def ensure_user(c, uid: int, username: str, display_name: str):
    ts = now_ms()
    username = str(username or "User")[:40]
    display_name = str(display_name or username)[:80]
    row = get_user(c, uid)
    if row is None:
        c.execute(
            "INSERT INTO users(user_id, username, display_name, created_at, updated_at) VALUES(?,?,?,?,?)",
            (int(uid), username, display_name, ts, ts),
        )
    else:
        if row["username"] != username or row["display_name"] != display_name:
            c.execute(
                "UPDATE users SET username = ?, display_name = ?, updated_at = ? WHERE user_id = ?",
                (username, display_name, ts, int(uid)),
            )


def resolve_roblox_user(name: str):
    name = str(name or "").strip().lstrip("@")
    if not name or len(name) > 40:
        return None
    with DB.read() as c:
        row = c.execute(
            "SELECT * FROM users WHERE lower(username) = lower(?) OR lower(display_name) = lower(?) LIMIT 1",
            (name, name),
        ).fetchone()
        if row is not None:
            return user_summary(row)
    if not USERNAME_RE.match(name):
        return None
    try:
        data = http_json(
            "https://users.roblox.com/v1/usernames/users",
            "POST",
            {"usernames": [name], "excludeBannedUsers": True},
        )
        items = data.get("data") or []
        if not items:
            return None
        item = items[0]
        uid = int(item["id"])
        uname = item.get("name") or name
        dname = item.get("displayName") or uname
        with DB.tx() as c:
            ensure_user(c, uid, uname, dname)
        return {"id": uid, "username": uname, "displayName": dname}
    except Exception:
        return None


def resolve_roblox_user_id(uid: int):
    with DB.read() as c:
        row = get_user(c, uid)
        if row is not None:
            return user_summary(row)
    try:
        info = http_json("https://users.roblox.com/v1/users/%d" % int(uid))
        uname = info.get("name") or ("User%d" % int(uid))
        dname = info.get("displayName") or uname
        with DB.tx() as c:
            ensure_user(c, uid, uname, dname)
        return {"id": int(uid), "username": uname, "displayName": dname}
    except Exception:
        return None


def fetch_roblox_profile(uid: int) -> dict:
    uid = int(uid)
    now = now_ms()
    with CACHE_LOCK:
        cached = PROFILE_CACHE.get(uid)
        if cached and now - cached[0] < PROFILE_TTL_MS:
            return dict(cached[1])
    with DB.read() as c:
        row = get_user(c, uid)
    result = {
        "id": uid,
        "username": row["username"] if row else ("User%d" % uid),
        "displayName": row["display_name"] if row else ("User%d" % uid),
        "description": "",
        "created": "",
        "avatarUrl": "",
        "profileUrl": "https://www.roblox.com/users/%d/profile" % uid,
        "fetched": False,
    }
    if not ROBLOX_OFFLINE:
        try:
            info = http_json("https://users.roblox.com/v1/users/%d" % uid)
            result.update(
                {
                    "username": info.get("name") or result["username"],
                    "displayName": info.get("displayName") or result["displayName"],
                    "description": info.get("description") or "",
                    "created": info.get("created") or "",
                    "fetched": True,
                }
            )
            if result["username"] != (row["username"] if row else ""):
                with DB.tx() as c:
                    ensure_user(c, uid, result["username"], result["displayName"])
        except Exception:
            pass
        try:
            thumb = http_json(
                "https://thumbnails.roblox.com/v1/users/avatar-headshot"
                "?userIds=%d&size=150x150&format=Png&isCircular=false" % uid
            )
            items = thumb.get("data") or []
            if items and items[0].get("imageUrl"):
                result["avatarUrl"] = items[0]["imageUrl"]
        except Exception:
            pass
    with CACHE_LOCK:
        PROFILE_CACHE[uid] = (now, dict(result))
    return result


def fetch_game_info(place_id: int) -> dict:
    place_id = int(place_id)
    now = now_ms()
    with CACHE_LOCK:
        cached = GAME_CACHE.get(place_id)
        if cached and now - cached[0] < GAME_TTL_MS:
            return dict(cached[1])
    result = {
        "placeId": place_id,
        "universeId": None,
        "name": "Place %d" % place_id,
        "creator": "",
        "iconUrl": "",
        "url": "https://www.roblox.com/games/%d" % place_id,
        "fetched": False,
    }
    if not ROBLOX_OFFLINE and place_id > 0:
        try:
            universe = http_json(
                "https://apis.roblox.com/universes/v1/places/%d/universe" % place_id
            )
            universe_id = int(universe.get("universeId") or 0)
            if universe_id > 0:
                result["universeId"] = universe_id
                games = http_json(
                    "https://games.roblox.com/v1/games?universeIds=%d" % universe_id
                )
                items = games.get("data") or []
                if items:
                    item = items[0]
                    creator = item.get("creator") or {}
                    result["name"] = item.get("name") or result["name"]
                    result["creator"] = creator.get("name") or ""
                    result["fetched"] = True
                try:
                    icons = http_json(
                        "https://thumbnails.roblox.com/v1/games/icons"
                        "?universeIds=%d&returnPolicy=PlaceHolder&size=150x150&format=Png&isCircular=false"
                        % universe_id
                    )
                    data = icons.get("data") or []
                    if data and data[0].get("imageUrl"):
                        result["iconUrl"] = data[0]["imageUrl"]
                except Exception:
                    pass
        except Exception:
            pass
    with CACHE_LOCK:
        GAME_CACHE[place_id] = (now, dict(result))
    return result


def parse_int(value, default=None):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def clamp_tz(value) -> int:
    n = parse_int(value, 0)
    if n is None:
        return 0
    return max(-840, min(840, n))


def clean_text(text, limit: int = MAX_MESSAGE_LEN) -> str:
    if not isinstance(text, str):
        text = str(text or "")
    text = text.replace("\r\n", "\n").replace("\r", "\n").strip()
    if len(text) > limit:
        text = text[:limit]
    return text


def dm_channel(a: int, b: int) -> str:
    lo, hi = (a, b) if a < b else (b, a)
    return "dm:%d:%d" % (lo, hi)


def parse_channel(channel: str):
    if not isinstance(channel, str):
        return None, None
    if channel == "global":
        return "global", None
    if channel.startswith("dm:"):
        parts = channel.split(":")
        if len(parts) == 3:
            a = parse_int(parts[1])
            b = parse_int(parts[2])
            if a and b and a != b:
                return "dm", (a, b)
    if channel.startswith("group:"):
        gid = channel[len("group:") :]
        if gid and len(gid) <= 64:
            return "group", gid
    return None, None
def create_session(c, uid: int, place_id: int, job_id: str, tz: int):
    token = uuid.uuid4().hex + uuid.uuid4().hex[:16]
    ts = now_ms()
    c.execute(
        "INSERT INTO sessions(token, user_id, place_id, job_id, timezone, created_at, last_seen) VALUES(?,?,?,?,?,?,?)",
        (token, int(uid), int(place_id or 0), str(job_id or "")[:96], clamp_tz(tz), ts, ts),
    )
    # Old expired sessions cleanup
    c.execute("DELETE FROM sessions WHERE last_seen < ?", (ts - 7 * 24 * 3600 * 1000,))
    return token


def auth_session(c, token: str):
    if not token or not isinstance(token, str):
        raise ApiError(401, "Требуется авторизация")
    tok = token.strip()
    if tok.lower().startswith("bearer "):
        tok = tok[7:].strip()
    session = c.execute("SELECT * FROM sessions WHERE token = ?", (tok,)).fetchone()
    if session is None:
        raise ApiError(401, "Сессия истекла, переподключитесь")
    c.execute("UPDATE sessions SET last_seen = ? WHERE token = ?", (now_ms(), tok))
    user = get_user(c, session["user_id"])
    if user is None:
        raise ApiError(401, "Пользователь не найден")
    return session, user


def touch_presence(c, token: str, place_id=None, job_id=None, tz=None):
    sets = ["last_seen = ?"]
    params = [now_ms()]
    if place_id is not None:
        sets.append("place_id = ?")
        params.append(parse_int(place_id, 0) or 0)
    if job_id is not None:
        sets.append("job_id = ?")
        params.append(str(job_id or "")[:96])
    if tz is not None:
        sets.append("timezone = ?")
        params.append(clamp_tz(tz))
    params.append(token)
    c.execute("UPDATE sessions SET " + ", ".join(sets) + " WHERE token = ?", params)


def is_friend(c, owner_id: int, friend_id: int) -> bool:
    row = c.execute(
        "SELECT 1 FROM friends WHERE owner_id = ? AND friend_id = ?",
        (int(owner_id), int(friend_id)),
    ).fetchone()
    return row is not None


def friends_list(c, uid: int):
    rows = c.execute(
        "SELECT u.* FROM friends f JOIN users u ON u.user_id = f.friend_id "
        "WHERE f.owner_id = ? ORDER BY lower(u.display_name), lower(u.username)",
        (int(uid),),
    ).fetchall()
    return [user_summary(r) for r in rows]


def group_summary(c, gid: str):
    g = c.execute("SELECT * FROM groups WHERE id = ?", (gid,)).fetchone()
    if g is None:
        return None
    members = c.execute(
        "SELECT u.* FROM group_members gm JOIN users u ON u.user_id = gm.user_id "
        "WHERE gm.group_id = ? ORDER BY gm.joined_at, u.user_id",
        (gid,),
    ).fetchall()
    return {
        "id": g["id"],
        "name": g["name"],
        "ownerId": int(g["owner_id"]),
        "createdAt": int(g["created_at"]),
        "members": [user_summary(r) for r in members],
    }


def groups_list(c, uid: int):
    rows = c.execute(
        "SELECT g.id FROM groups g JOIN group_members gm ON gm.group_id = g.id "
        "WHERE gm.user_id = ? ORDER BY g.created_at, g.id",
        (int(uid),),
    ).fetchall()
    out = []
    for r in rows:
        g = group_summary(c, r["id"])
        if g is not None:
            out.append(g)
    return out


def is_group_member(c, gid: str, uid: int) -> bool:
    row = c.execute(
        "SELECT 1 FROM group_members WHERE group_id = ? AND user_id = ?",
        (gid, int(uid)),
    ).fetchone()
    return row is not None


def dms_list(c, uid: int):
    rows = c.execute(
        "SELECT * FROM dm_conversations WHERE user_low = ? OR user_high = ? "
        "ORDER BY last_message_at DESC LIMIT 100",
        (int(uid), int(uid)),
    ).fetchall()
    out = []
    seen = set()
    for r in rows:
        peer = int(r["user_high"]) if int(r["user_low"]) == int(uid) else int(r["user_low"])
        if peer in seen:
            continue
        seen.add(peer)
        u = get_user(c, peer)
        if u is None:
            continue
        item = user_summary(u)
        item["lastMessageAt"] = int(r["last_message_at"])
        out.append(item)
    return out


def can_access_channel(c, uid: int, channel: str) -> bool:
    kind, info = parse_channel(channel)
    if kind == "global":
        return True
    if kind == "dm":
        return int(uid) in info
    if kind == "group":
        return is_group_member(c, info, uid)
    return False


def get_message_row(c, message_id: int):
    return c.execute("SELECT * FROM messages WHERE id = ?", (int(message_id),)).fetchone()


def serialize_reply(c, reply_to) -> dict | None:
    if not reply_to:
        return None
    target = get_message_row(c, int(reply_to))
    if target is None:
        return {"id": int(reply_to), "deleted": True, "text": "", "author": None}
    author = get_user(c, int(target["author_id"]))
    if author is None:
        author_info = {"id": int(target["author_id"]), "username": "Unknown", "displayName": "Unknown"}
    else:
        author_info = user_summary(author)
    deleted = bool(target["deleted"])
    text = "" if deleted else clean_text(target["text"], 180)
    return {
        "id": int(target["id"]),
        "deleted": deleted,
        "text": text,
        "author": author_info,
    }


def serialize_message(c, row) -> dict:
    author = get_user(c, int(row["author_id"]))
    if author is None:
        author = {"user_id": int(row["author_id"]), "username": "Unknown", "display_name": "Unknown"}
    deleted = bool(row["deleted"]) if "deleted" in row.keys() else False
    if deleted:
        reactions = {}
        meta = {}
        mentions = []
    else:
        reaction_rows = c.execute(
            "SELECT emoji, user_id FROM reactions WHERE message_id = ? ORDER BY created_at, user_id",
            (int(row["id"]),),
        ).fetchall()
        reactions = {}
        for rr in reaction_rows:
            reactions.setdefault(rr["emoji"], []).append(int(rr["user_id"]))
        try:
            meta = json.loads(row["meta"] or "{}")
        except Exception:
            meta = {}
        try:
            mentions = [int(x) for x in json.loads(row["mentions"] or "[]")]
        except Exception:
            mentions = []
    reply_to = row["reply_to"] if "reply_to" in row.keys() else None
    deleted_at = row["deleted_at"] if "deleted_at" in row.keys() else None
    return {
        "id": int(row["id"]),
        "channel": row["channel"],
        "author": user_summary(author),
        "text": "" if deleted else row["text"],
        "createdAt": int(row["created_at"]),
        "editedAt": int(row["edited_at"]) if row["edited_at"] is not None else None,
        "deleted": deleted,
        "deletedAt": int(deleted_at) if deleted_at is not None else None,
        "replyTo": serialize_reply(c, reply_to),
        "meta": meta,
        "mentions": mentions,
        "reactions": reactions,
    }


def set_typing(uid: int, username: str, display_name: str, channel: str) -> None:
    with TYPING_LOCK:
        now = now_ms()
        TYPING[(int(uid), channel)] = {
            "userId": int(uid),
            "username": username,
            "displayName": display_name,
            "channel": channel,
            "expiresAt": now + TYPING_TTL_MS,
        }
        expired = [k for k, v in TYPING.items() if v.get("expiresAt", 0) <= now]
        for k in expired[:200]:
            TYPING.pop(k, None)


def clear_typing(uid: int, channel: str | None = None) -> None:
    with TYPING_LOCK:
        if channel is None:
            for k in [k for k in TYPING if k[0] == int(uid)]:
                TYPING.pop(k, None)
        else:
            TYPING.pop((int(uid), channel), None)


def typing_list(c, uid: int) -> list:
    now = now_ms()
    with TYPING_LOCK:
        expired = [k for k, v in TYPING.items() if v.get("expiresAt", 0) <= now]
        for k in expired:
            TYPING.pop(k, None)
        items = [
            dict(v)
            for v in TYPING.values()
            if int(v.get("userId", 0)) != int(uid)
        ]
    out = []
    for item in items:
        if can_access_channel(c, uid, item["channel"]):
            out.append(item)
    out.sort(key=lambda x: (x["channel"], x["userId"]))
    return out


def compute_mentions(c, text: str, channel: str, author_id: int):
    names = set(m.group(1).lower() for m in MENTION_RE.finditer(text or ""))
    names -= RESERVED_MENTIONS
    if not names:
        return []
    placeholders = ",".join("?" for _ in names)
    rows = c.execute(
        "SELECT user_id, username FROM users WHERE lower(username) IN (%s)" % placeholders,
        tuple(names),
    ).fetchall()
    kind, info = parse_channel(channel)
    out = []
    for r in rows:
        uid = int(r["user_id"])
        if uid == int(author_id):
            continue
        if kind == "global":
            out.append(uid)
        elif kind == "dm":
            if uid in info:
                out.append(uid)
        elif kind == "group":
            if is_group_member(c, info, uid):
                out.append(uid)
    out.sort()
    return out


def sync_message_pings(c, msg_row, mentions, new_message: bool):
    mid = int(msg_row["id"])
    existing = {
        int(r["user_id"]) for r in c.execute("SELECT user_id FROM pings WHERE message_id = ?", (mid,)).fetchall()
    }
    wanted = set(int(x) for x in mentions)
    now = now_ms()
    if not new_message:
        for uid in existing - wanted:
            c.execute("DELETE FROM pings WHERE message_id = ? AND user_id = ?", (mid, uid))
    for uid in wanted:
        if uid not in existing:
            c.execute(
                "INSERT OR IGNORE INTO pings(user_id, message_id, channel, created_at, seen) VALUES(?,?,?,?,0)",
                (uid, mid, msg_row["channel"], now),
            )


MAX_EVENTS = 5000


def add_event(c, etype: str, channel: str, payload: dict):
    c.execute(
        "INSERT INTO events(type, channel, payload, created_at) VALUES(?,?,?,?)",
        (etype, channel, json.dumps(payload, ensure_ascii=False, separators=(",", ":")), now_ms()),
    )
    # Keep the event log bounded; clients that were offline for very long simply
    # reload history for the channels they open after reconnecting.
    c.execute("DELETE FROM events WHERE id <= (SELECT COALESCE(MAX(id), 0) - ? FROM events)", (MAX_EVENTS,))


def pings_counts(c, uid: int) -> dict:
    rows = c.execute(
        "SELECT channel, COUNT(*) AS n FROM pings WHERE user_id = ? AND seen = 0 GROUP BY channel",
        (int(uid),),
    ).fetchall()
    by_channel = {r["channel"]: int(r["n"]) for r in rows}
    return {"total": sum(by_channel.values()), "byChannel": by_channel}


def online_context(c, uid: int, session):
    cutoff = now_ms() - ONLINE_WINDOW_MS
    rows = c.execute(
        "SELECT user_id, place_id, job_id, MAX(last_seen) AS ls FROM sessions "
        "WHERE last_seen >= ? GROUP BY user_id",
        (cutoff,),
    ).fetchall()
    my_place = parse_int(session["place_id"], 0) or 0
    my_job = session["job_id"] or ""
    online = []
    same_server = []
    for r in rows:
        other = int(r["user_id"])
        online.append(other)
        if other == int(uid):
            continue
        p = parse_int(r["place_id"], 0) or 0
        j = r["job_id"] or ""
        if my_job and my_place and p == my_place and j == my_job:
            same_server.append(other)
    return sorted(set(online)), sorted(set(same_server))


def poll_events(c, uid: int, since: int):
    rows = c.execute("SELECT * FROM events WHERE id > ? ORDER BY id ASC LIMIT 600", (int(since),)).fetchall()
    out = []
    cursor = int(since)
    for r in rows:
        cursor = int(r["id"])
        channel = r["channel"] or ""
        if not can_access_channel(c, uid, channel):
            continue
        try:
            payload = json.loads(r["payload"])
        except Exception:
            continue
        out.append(
            {
                "id": int(r["id"]),
                "type": r["type"],
                "channel": channel,
                "payload": payload,
                "createdAt": int(r["created_at"]),
            }
        )
        if len(out) >= 300:
            break
    return out, cursor
def api_join(body: dict) -> dict:
    uid = parse_int(body.get("userId"))
    if not uid or uid < 1:
        raise ApiError(400, "Некорректный userId")
    username = str(body.get("username") or "").strip()
    if not USERNAME_RE.match(username):
        raise ApiError(400, "Некорректный username")
    display = clean_text(body.get("displayName") or username, 80) or username
    place_id = parse_int(body.get("placeId"), 0) or 0
    job_id = str(body.get("jobId") or "")[:96]
    tz = clamp_tz(body.get("timezone"))
    with DB.tx() as c:
        ensure_user(c, uid, username, display)
        token = create_session(c, uid, place_id, job_id, tz)
        row = get_user(c, uid)
        user = user_summary(row)
    return {
        "ok": True,
        "token": token,
        "self": user,
        "chatName": CHAT_NAME,
        "emojis": REACTION_EMOJIS,
        "serverTime": now_ms(),
        "version": VERSION,
    }


def api_leave(session, user) -> dict:
    with DB.tx() as c:
        c.execute("DELETE FROM sessions WHERE token = ?", (session["token"],))
    clear_typing(int(user["user_id"]))
    return {"ok": True}


def api_bootstrap(session, user) -> dict:
    uid = int(user["user_id"])
    with DB.read() as c:
        max_ev = c.execute("SELECT COALESCE(MAX(id), 0) AS m FROM events").fetchone()["m"]
        online, same_server = online_context(c, uid, session)
        payload = {
            "ok": True,
            "self": user_summary(user),
            "chatName": CHAT_NAME,
            "emojis": REACTION_EMOJIS,
            "cursor": int(max_ev),
            "friends": friends_list(c, uid),
            "groups": groups_list(c, uid),
            "dms": dms_list(c, uid),
            "online": online,
            "sameServer": same_server,
            "pings": pings_counts(c, uid),
            "typing": typing_list(c, uid),
            "features": FEATURES,
            "serverTime": now_ms(),
        }
    return payload


def api_poll(session, user, query: dict) -> dict:
    uid = int(user["user_id"])
    since = parse_int(query.get("since"), 0) or 0
    if since < 0:
        since = 0
    with DB.tx() as c:
        touch_presence(
            c,
            session["token"],
            query.get("placeId"),
            query.get("jobId"),
            query.get("tz"),
        )
        session = c.execute("SELECT * FROM sessions WHERE token = ?", (session["token"],)).fetchone()
        max_ev = int(c.execute("SELECT COALESCE(MAX(id), 0) AS m FROM events").fetchone()["m"])
        if since > max_ev:
            since = max_ev
        events, cursor = poll_events(c, uid, since)
        online, same_server = online_context(c, uid, session)
        payload = {
            "ok": True,
            "events": events,
            "cursor": cursor,
            "friends": friends_list(c, uid),
            "groups": groups_list(c, uid),
            "dms": dms_list(c, uid),
            "online": online,
            "sameServer": same_server,
            "pings": pings_counts(c, uid),
            "typing": typing_list(c, uid),
            "serverTime": now_ms(),
        }
    return payload


def api_friends_add(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    target = None
    target_id = parse_int(body.get("userId"))
    if target_id:
        target = resolve_roblox_user_id(target_id)
    else:
        name = str(body.get("name") or "").strip()
        if not name:
            raise ApiError(400, "Укажите ник игрока")
        target = resolve_roblox_user(name)
    if target is None:
        raise ApiError(404, "Игрок не найден")
    tid = int(target["id"])
    if tid == uid:
        raise ApiError(400, "Нельзя добавить себя в друзья")
    with DB.tx() as c:
        ensure_user(c, tid, target["username"], target["displayName"])
        c.execute(
            "INSERT OR IGNORE INTO friends(owner_id, friend_id, created_at) VALUES(?,?,?)",
            (uid, tid, now_ms()),
        )
        friends = friends_list(c, uid)
    return {"ok": True, "friend": target, "friends": friends}


def api_friends_remove(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    tid = parse_int(body.get("userId"))
    if not tid:
        raise ApiError(400, "Некорректный userId")
    with DB.tx() as c:
        c.execute("DELETE FROM friends WHERE owner_id = ? AND friend_id = ?", (uid, tid))
        friends = friends_list(c, uid)
    return {"ok": True, "friends": friends}


def validate_group_name(name) -> str:
    name = clean_text(name, 40)
    if not name:
        raise ApiError(400, "Введите название группы")
    return name


def validate_group_members(c, owner_id: int, raw_ids, current_members=None):
    if not isinstance(raw_ids, list):
        raw_ids = []
    ids = []
    seen = set()
    for raw in raw_ids:
        n = parse_int(raw)
        if not n or n == owner_id or n in seen:
            continue
        seen.add(n)
        ids.append(n)
    if len(ids) > MAX_GROUP_FRIENDS:
        raise ApiError(400, "В группе может быть не больше %d друзей" % MAX_GROUP_FRIENDS)
    current = set(current_members or [])
    for n in ids:
        if get_user(c, n) is None:
            raise ApiError(404, "Один из участников не найден")
        if n not in current and not is_friend(c, owner_id, n):
            raise ApiError(400, "Добавлять в группу можно только друзей")
    return ids


def api_groups_create(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    name = validate_group_name(body.get("name"))
    with DB.tx() as c:
        member_ids = validate_group_members(c, uid, body.get("memberIds") or [])
        gid = "g" + uuid.uuid4().hex[:10]
        ts = now_ms()
        c.execute(
            "INSERT INTO groups(id, name, owner_id, created_at, updated_at) VALUES(?,?,?,?,?)",
            (gid, name, uid, ts, ts),
        )
        c.execute(
            "INSERT OR IGNORE INTO group_members(group_id, user_id, joined_at) VALUES(?,?,?)",
            (gid, uid, ts),
        )
        for i, mid in enumerate(member_ids):
            c.execute(
                "INSERT OR IGNORE INTO group_members(group_id, user_id, joined_at) VALUES(?,?,?)",
                (gid, mid, ts + i + 1),
            )
        group = group_summary(c, gid)
        groups = groups_list(c, uid)
    return {"ok": True, "group": group, "groups": groups}


def api_groups_update(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    gid = str(body.get("groupId") or "")
    with DB.tx() as c:
        g = c.execute("SELECT * FROM groups WHERE id = ?", (gid,)).fetchone()
        if g is None:
            raise ApiError(404, "Группа не найдена")
        if int(g["owner_id"]) != uid:
            raise ApiError(403, "Только владелец может изменить группу")
        name = validate_group_name(body.get("name")) if body.get("name") is not None else g["name"]
        current_rows = c.execute(
            "SELECT user_id FROM group_members WHERE group_id = ? AND user_id != ?", (gid, uid)
        ).fetchall()
        current_ids = [int(r["user_id"]) for r in current_rows]
        if body.get("memberIds") is not None:
            member_ids = validate_group_members(c, uid, body.get("memberIds"), current_ids)
            c.execute("DELETE FROM group_members WHERE group_id = ? AND user_id != ?", (gid, uid))
            ts = now_ms()
            for i, mid in enumerate(member_ids):
                c.execute(
                    "INSERT OR IGNORE INTO group_members(group_id, user_id, joined_at) VALUES(?,?,?)",
                    (gid, mid, ts + i + 1),
                )
        c.execute(
            "UPDATE groups SET name = ?, updated_at = ? WHERE id = ?", (name, now_ms(), gid)
        )
        group = group_summary(c, gid)
        groups = groups_list(c, uid)
    return {"ok": True, "group": group, "groups": groups}


def api_groups_leave(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    gid = str(body.get("groupId") or "")
    with DB.tx() as c:
        g = c.execute("SELECT * FROM groups WHERE id = ?", (gid,)).fetchone()
        if g is None:
            raise ApiError(404, "Группа не найдена")
        if not is_group_member(c, gid, uid):
            raise ApiError(403, "Вы не участник группы")
        deleted = False
        if int(g["owner_id"]) == uid:
            c.execute("DELETE FROM group_members WHERE group_id = ?", (gid,))
            c.execute("DELETE FROM groups WHERE id = ?", (gid,))
            deleted = True
        else:
            c.execute("DELETE FROM group_members WHERE group_id = ? AND user_id = ?", (gid, uid))
        groups = groups_list(c, uid)
    return {"ok": True, "deleted": deleted, "groups": groups}
def validate_channel_for_write(c, uid: int, channel: str):
    kind, info = parse_channel(channel)
    if kind is None:
        raise ApiError(400, "Некорректный канал")
    if kind == "global":
        return
    if kind == "dm":
        a, b = info
        if uid not in (a, b):
            raise ApiError(403, "Нет доступа к этому диалогу")
        peer = b if uid == a else a
        if get_user(c, peer) is None:
            raise ApiError(404, "Собеседник не найден")
        return
    if kind == "group":
        if not is_group_member(c, info, uid):
            raise ApiError(403, "Вы не участник группы")
        return


def api_messages_send(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    channel = str(body.get("channel") or "global")
    text = clean_text(body.get("text"))
    if not text:
        raise ApiError(400, "Пустое сообщение")
    raw_reply = body.get("replyTo")
    reply_to = None
    if raw_reply is not None and raw_reply != "":
        if isinstance(raw_reply, bool):
            raise ApiError(400, "Некорректный replyTo")
        reply_to = parse_int(raw_reply)
        if not reply_to or reply_to < 1:
            raise ApiError(400, "Некорректный replyTo")
    with DB.tx() as c:
        validate_channel_for_write(c, uid, channel)
        if reply_to:
            target = get_message_row(c, reply_to)
            if target is None:
                raise ApiError(404, "Сообщение для ответа не найдено")
            if target["channel"] != channel:
                raise ApiError(400, "Ответ возможен только в том же канале")
            if bool(target["deleted"]):
                raise ApiError(400, "Нельзя ответить на удалённое сообщение")
        meta = {
            "placeId": parse_int(session["place_id"], 0) or 0,
            "jobId": session["job_id"] or "",
            "timezone": clamp_tz(session["timezone"]),
        }
        mentions = compute_mentions(c, text, channel, uid)
        ts = now_ms()
        cur = c.execute(
            "INSERT INTO messages(channel, author_id, text, created_at, meta, mentions, reply_to) VALUES(?,?,?,?,?,?,?)",
            (
                channel,
                uid,
                text,
                ts,
                json.dumps(meta, ensure_ascii=False, separators=(",", ":")),
                json.dumps(mentions),
                reply_to if reply_to else None,
            ),
        )
        mid = int(cur.lastrowid)
        kind, info = parse_channel(channel)
        if kind == "dm":
            a, b = info
            lo, hi = (a, b) if a < b else (b, a)
            c.execute(
                "INSERT INTO dm_conversations(user_low, user_high, created_at, last_message_at) VALUES(?,?,?,?) "
                "ON CONFLICT(user_low, user_high) DO UPDATE SET last_message_at = excluded.last_message_at",
                (lo, hi, ts, ts),
            )
        row = get_message_row(c, mid)
        sync_message_pings(c, row, mentions, True)
        message = serialize_message(c, row)
        add_event(c, "message", channel, {"message": message})
    clear_typing(uid, channel)
    return {"ok": True, "message": message}


def api_messages_edit(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    mid = parse_int(body.get("messageId"))
    if not mid:
        raise ApiError(400, "Некорректный messageId")
    text = clean_text(body.get("text"))
    if not text:
        raise ApiError(400, "Пустое сообщение")
    with DB.tx() as c:
        row = get_message_row(c, mid)
        if row is None:
            raise ApiError(404, "Сообщение не найдено")
        if int(row["author_id"]) != uid:
            raise ApiError(403, "Редактировать можно только свои сообщения")
        if bool(row["deleted"]):
            raise ApiError(400, "Сообщение удалено")
        channel = row["channel"]
        if not can_access_channel(c, uid, channel):
            raise ApiError(403, "Нет доступа к каналу")
        mentions = compute_mentions(c, text, channel, uid)
        ts = now_ms()
        c.execute(
            "UPDATE messages SET text = ?, edited_at = ?, mentions = ? WHERE id = ?",
            (text, ts, json.dumps(mentions), mid),
        )
        row = get_message_row(c, mid)
        sync_message_pings(c, row, mentions, False)
        message = serialize_message(c, row)
        add_event(c, "message_edit", channel, {"message": message})
    return {"ok": True, "message": message}


def api_messages_delete(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    mid = parse_int(body.get("messageId"))
    if not mid:
        raise ApiError(400, "Некорректный messageId")
    with DB.tx() as c:
        row = get_message_row(c, mid)
        if row is None:
            raise ApiError(404, "Сообщение не найдено")
        if int(row["author_id"]) != uid:
            raise ApiError(403, "Удалять можно только свои сообщения")
        channel = row["channel"]
        if not can_access_channel(c, uid, channel):
            raise ApiError(403, "Нет доступа к каналу")
        if not bool(row["deleted"]):
            ts = now_ms()
            c.execute(
                "UPDATE messages SET deleted = 1, deleted_at = ?, text = '', mentions = '[]', meta = '{}', "
                "reply_to = NULL WHERE id = ?",
                (ts, mid),
            )
            c.execute("DELETE FROM reactions WHERE message_id = ?", (mid,))
            c.execute("DELETE FROM pings WHERE message_id = ?", (mid,))
            row = get_message_row(c, mid)
            message = serialize_message(c, row)
            add_event(c, "message_delete", channel, {"message": message})
        else:
            message = serialize_message(c, row)
    return {"ok": True, "message": message}


def api_messages_react(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    mid = parse_int(body.get("messageId"))
    emoji = str(body.get("emoji") or "")
    if not mid:
        raise ApiError(400, "Некорректный messageId")
    if emoji not in REACTION_EMOJIS:
        raise ApiError(400, "Недопустимая реакция")
    with DB.tx() as c:
        row = get_message_row(c, mid)
        if row is None:
            raise ApiError(404, "Сообщение не найдено")
        if bool(row["deleted"]):
            raise ApiError(400, "Сообщение удалено")
        channel = row["channel"]
        if not can_access_channel(c, uid, channel):
            raise ApiError(403, "Нет доступа к каналу")
        existing = c.execute(
            "SELECT 1 FROM reactions WHERE message_id = ? AND user_id = ? AND emoji = ?",
            (mid, uid, emoji),
        ).fetchone()
        if existing:
            c.execute(
                "DELETE FROM reactions WHERE message_id = ? AND user_id = ? AND emoji = ?",
                (mid, uid, emoji),
            )
        else:
            c.execute(
                "INSERT INTO reactions(message_id, user_id, emoji, created_at) VALUES(?,?,?,?)",
                (mid, uid, emoji, now_ms()),
            )
        message = serialize_message(c, row)
        reactions = message["reactions"]
        add_event(
            c,
            "message_reaction",
            channel,
            {"messageId": mid, "channel": channel, "reactions": reactions},
        )
    return {"ok": True, "messageId": mid, "reactions": reactions}


def api_message_get(session, user, query: dict) -> dict:
    uid = int(user["user_id"])
    mid = parse_int(query.get("messageId"))
    if not mid:
        raise ApiError(400, "Некорректный messageId")
    with DB.read() as c:
        row = get_message_row(c, mid)
        if row is None:
            raise ApiError(404, "Сообщение не найдено")
        if not can_access_channel(c, uid, row["channel"]):
            raise ApiError(403, "Нет доступа к каналу")
        message = serialize_message(c, row)
    return {"ok": True, "message": message}


def api_search(session, user, query: dict) -> dict:
    uid = int(user["user_id"])
    channel = str(query.get("channel") or "")
    q = clean_text(query.get("q"), MAX_SEARCH_LEN + 1)
    if len(q) < 1:
        raise ApiError(400, "Слишком короткий запрос")
    if len(q) > MAX_SEARCH_LEN:
        raise ApiError(400, "Слишком длинный поисковый запрос")
    limit = parse_int(query.get("limit"), SEARCH_LIMIT_DEFAULT) or SEARCH_LIMIT_DEFAULT
    limit = max(1, min(50, limit))
    pattern = "%" + q.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"
    with DB.read() as c:
        if not can_access_channel(c, uid, channel):
            raise ApiError(403, "Нет доступа к каналу")
        rows = c.execute(
            "SELECT * FROM messages WHERE channel = ? AND deleted = 0 AND text LIKE ? ESCAPE '\\' "
            "ORDER BY id DESC LIMIT ?",
            (channel, pattern, limit),
        ).fetchall()
        results = [serialize_message(c, r) for r in rows]
    return {"ok": True, "query": q, "results": results, "count": len(results)}


def api_typing(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    channel = str(body.get("channel") or "")
    with DB.read() as c:
        validate_channel_for_write(c, uid, channel)
    set_typing(uid, user["username"], user["display_name"], channel)
    return {"ok": True}


def api_history(session, user, query: dict) -> dict:
    uid = int(user["user_id"])
    channel = str(query.get("channel") or "")
    limit = parse_int(query.get("limit"), 50) or 50
    limit = max(1, min(100, limit))
    before = parse_int(query.get("before"))
    with DB.read() as c:
        if not can_access_channel(c, uid, channel):
            raise ApiError(403, "Нет доступа к каналу")
        if before:
            rows = c.execute(
                "SELECT * FROM messages WHERE channel = ? AND id < ? ORDER BY id DESC LIMIT ?",
                (channel, before, limit),
            ).fetchall()
        else:
            rows = c.execute(
                "SELECT * FROM messages WHERE channel = ? ORDER BY id DESC LIMIT ?",
                (channel, limit),
            ).fetchall()
        rows = list(reversed(rows))
        messages = [serialize_message(c, r) for r in rows]
        has_more = False
        if rows:
            oldest = int(rows[0]["id"])
            row = c.execute(
                "SELECT 1 FROM messages WHERE channel = ? AND id < ? LIMIT 1",
                (channel, oldest),
            ).fetchone()
            has_more = row is not None
    return {"ok": True, "messages": messages, "hasMore": has_more}


def api_pings_read(session, user, body: dict) -> dict:
    uid = int(user["user_id"])
    channel = body.get("channel")
    with DB.tx() as c:
        if channel:
            c.execute(
                "UPDATE pings SET seen = 1 WHERE user_id = ? AND channel = ? AND seen = 0",
                (uid, str(channel)),
            )
        else:
            c.execute("UPDATE pings SET seen = 1 WHERE user_id = ? AND seen = 0", (uid,))
        counts = pings_counts(c, uid)
    return {"ok": True, "pings": counts}


def api_profile(session, user, query: dict) -> dict:
    uid = int(user["user_id"])
    target = parse_int(query.get("userId"))
    if not target or target < 1:
        raise ApiError(400, "Некорректный userId")
    profile = fetch_roblox_profile(target)
    with DB.read() as c:
        profile["isFriend"] = is_friend(c, uid, target)
        cutoff = now_ms() - ONLINE_WINDOW_MS
        sess = c.execute(
            "SELECT 1 FROM sessions WHERE user_id = ? AND last_seen >= ? LIMIT 1",
            (target, cutoff),
        ).fetchone()
        profile["online"] = sess is not None
        if not profile.get("fetched"):
            row = get_user(c, target)
            if row is not None:
                profile["username"] = row["username"]
                profile["displayName"] = row["display_name"]
        profile["sameServer"] = False
        if profile["online"]:
            my_place = parse_int(session["place_id"], 0) or 0
            my_job = session["job_id"] or ""
            if my_job and my_place:
                row = c.execute(
                    "SELECT 1 FROM sessions WHERE user_id = ? AND place_id = ? AND job_id = ? AND last_seen >= ? LIMIT 1",
                    (target, my_place, my_job, cutoff),
                ).fetchone()
                profile["sameServer"] = row is not None
    return {"ok": True, "profile": profile}


def api_gameinfo(session, user, query: dict) -> dict:
    place = parse_int(query.get("placeId"))
    if not place or place < 1:
        raise ApiError(400, "Некорректный placeId")
    return {"ok": True, "game": fetch_game_info(place)}


def authenticate(token, presence=None):
    with DB.tx() as c:
        session, user = auth_session(c, token)
        if presence:
            touch_presence(
                c,
                session["token"],
                presence.get("placeId"),
                presence.get("jobId"),
                presence.get("timezone"),
            )
            session = c.execute(
                "SELECT * FROM sessions WHERE token = ?", (session["token"],)
            ).fetchone()
        return session, user


def query_params(query: dict, *names):
    out = {}
    for n in names:
        v = query.get(n)
        if isinstance(v, list):
            v = v[0] if v else None
        out[n] = v
    return out


def dispatch_get(path: str, query: dict, token: str) -> dict:
    if path == "/health" or path == "/":
        return {
            "ok": True,
            "name": CHAT_NAME,
            "version": VERSION,
            "time": now_ms(),
            "robloxOffline": ROBLOX_OFFLINE,
            "features": FEATURES,
        }
    if path == "/api/poll":
        tok = token or query_params(query, "token")["token"]
        presence = query_params(query, "placeId", "jobId", "tz")
        session, user = authenticate(tok, {"placeId": presence["placeId"], "jobId": presence["jobId"], "timezone": presence["tz"]})
        return api_poll(session, user, query)
    if path == "/api/bootstrap":
        tok = token or query_params(query, "token")["token"]
        session, user = authenticate(tok)
        return api_bootstrap(session, user)
    if path == "/api/history":
        tok = token or query_params(query, "token")["token"]
        session, user = authenticate(tok)
        return api_history(session, user, query)
    if path == "/api/message":
        tok = token or query_params(query, "token")["token"]
        session, user = authenticate(tok)
        return api_message_get(session, user, query)
    if path == "/api/search":
        tok = token or query_params(query, "token")["token"]
        session, user = authenticate(tok)
        return api_search(session, user, query)
    if path == "/api/profile":
        tok = token or query_params(query, "token")["token"]
        session, user = authenticate(tok)
        return api_profile(session, user, query)
    if path == "/api/gameinfo":
        tok = token or query_params(query, "token")["token"]
        session, user = authenticate(tok)
        return api_gameinfo(session, user, query)
    raise ApiError(404, "Неизвестный путь")


def dispatch_post(path: str, body: dict, token: str) -> dict:
    if path == "/api/join":
        return api_join(body)
    with DB.tx() as c:
        session, user = auth_session(c, token or body.get("token"))
        touch_presence(
            c,
            session["token"],
            body.get("placeId"),
            body.get("jobId"),
            body.get("timezone"),
        )
        session = c.execute(
            "SELECT * FROM sessions WHERE token = ?", (session["token"],)
        ).fetchone()
        user = get_user(c, session["user_id"])
    if path == "/api/leave":
        return api_leave(session, user)
    if path == "/api/friends/add":
        return api_friends_add(session, user, body)
    if path == "/api/friends/remove":
        return api_friends_remove(session, user, body)
    if path == "/api/groups/create":
        return api_groups_create(session, user, body)
    if path == "/api/groups/update":
        return api_groups_update(session, user, body)
    if path == "/api/groups/leave":
        return api_groups_leave(session, user, body)
    if path == "/api/messages":
        return api_messages_send(session, user, body)
    if path == "/api/messages/edit":
        return api_messages_edit(session, user, body)
    if path == "/api/messages/delete":
        return api_messages_delete(session, user, body)
    if path == "/api/messages/react":
        return api_messages_react(session, user, body)
    if path == "/api/typing":
        return api_typing(session, user, body)
    if path == "/api/pings/read":
        return api_pings_read(session, user, body)
    raise ApiError(404, "Неизвестный путь")


DB = None


def init_app(db_path: str):
    global DB
    DB = Database(db_path)
    with CACHE_LOCK:
        PROFILE_CACHE.clear()
        GAME_CACHE.clear()
    with TYPING_LOCK:
        TYPING.clear()


class DermoHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "DermoChat/" + VERSION

    def log_message(self, fmt, *args):
        pass

    def _cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header(
            "Access-Control-Allow-Headers",
            "Content-Type, X-Dermo-Token, Authorization",
        )

    def _json(self, status: int, obj: dict):
        body = json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self._cors()
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _token(self) -> str:
        tok = self.headers.get("X-Dermo-Token") or self.headers.get("Authorization") or ""
        return tok.strip()

    def do_OPTIONS(self):
        self.send_response(204)
        self._cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        raw_query = urllib.parse.parse_qs(parsed.query, keep_blank_values=True)
        query = {k: (v[-1] if v else "") for k, v in raw_query.items()}
        try:
            result = dispatch_get(parsed.path, query, self._token())
            self._json(200, result)
        except ApiError as exc:
            self._json(exc.status, {"ok": False, "error": exc.message})
        except Exception as exc:
            print("[Dermo] GET %s error: %r" % (parsed.path, exc), file=sys.stderr)
            self._json(500, {"ok": False, "error": "Внутренняя ошибка сервера"})

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query, keep_blank_values=True)
        try:
            length = parse_int(self.headers.get("Content-Length"), 0) or 0
            if length < 0 or length > MAX_BODY_BYTES:
                raise ApiError(413, "Слишком большой запрос")
            raw = self.rfile.read(length) if length > 0 else b"{}"
            try:
                body = json.loads(raw.decode("utf-8") or "{}")
            except Exception:
                raise ApiError(400, "Некорректный JSON")
            if not isinstance(body, dict):
                raise ApiError(400, "Ожидался JSON-объект")
            token = self._token() or query_params(query, "token")["token"] or ""
            result = dispatch_post(parsed.path, body, token)
            self._json(200, result)
        except ApiError as exc:
            self._json(exc.status, {"ok": False, "error": exc.message})
        except Exception as exc:
            print("[Dermo] POST %s error: %r" % (parsed.path, exc), file=sys.stderr)
            self._json(500, {"ok": False, "error": "Внутренняя ошибка сервера"})


class DermoServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_server(host: str, port: int, db_path: str):
    init_app(db_path)
    return DermoServer((host, int(port)), DermoHandler)


def local_ip() -> str:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.connect(("8.8.8.8", 80))
            return s.getsockname()[0]
        finally:
            s.close()
    except Exception:
        try:
            return socket.gethostbyname(socket.gethostname())
        except Exception:
            return "127.0.0.1"


def main(argv=None):
    parser = argparse.ArgumentParser(description="Dermo Chat server")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument(
        "--db",
        default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "dermo_chat.db"),
    )
    args = parser.parse_args(argv)
    httpd = make_server(args.host, args.port, args.db)
    print("Dermo Chat server v%s" % VERSION)
    print("  Local: http://127.0.0.1:%d" % args.port)
    if args.host in ("0.0.0.0", "::"):
        print("  LAN:   http://%s:%d   <- укажите этот адрес в Dermo Chat Settings" % (local_ip(), args.port))
    else:
        print("  URL:   http://%s:%d" % (args.host, args.port))
    print("  DB:    %s" % os.path.abspath(args.db))
    print("  Chat:  %s" % CHAT_NAME)
    print("Остановка: Ctrl+C")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nОстановка сервера...")
    finally:
        httpd.server_close()


if __name__ == "__main__":
    main()
