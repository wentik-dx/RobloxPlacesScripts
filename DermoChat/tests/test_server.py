#!/usr/bin/env python3
"""Integration tests for Dermo server.py (offline Roblox mode, temp SQLite)."""
from __future__ import annotations

import json
import os
import pathlib
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

os.environ["DERMO_OFFLINE"] = "1"
import server  # noqa: E402


class ServerTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db_path = os.path.join(self.tmp.name, "dermo_test.db")
        self.httpd = server.make_server("127.0.0.1", 0, self.db_path)
        self.port = self.httpd.server_address[1]
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.port}"

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.thread.join(timeout=3)
        self.tmp.cleanup()

    def api(self, method, path, token=None, body=None):
        headers = {"Accept": "application/json"}
        data = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers["Content-Type"] = "application/json"
        if token:
            headers["X-Dermo-Token"] = token
        req = urllib.request.Request(self.base + path, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                return resp.status, json.loads(resp.read().decode("utf-8"))
        except urllib.error.HTTPError as exc:
            try:
                return exc.code, json.loads(exc.read().decode("utf-8"))
            finally:
                exc.close()

    def ok(self, method, path, token=None, body=None):
        status, data = self.api(method, path, token=token, body=body)
        self.assertEqual(status, 200, f"{method} {path}: {status} {data}")
        self.assertTrue(data.get("ok"), data)
        return data

    def join(self, uid, username, display=None, place=10, job="job1", tz=0):
        data = self.ok(
            "POST",
            "/api/join",
            body={
                "userId": uid,
                "username": username,
                "displayName": display or username,
                "placeId": place,
                "jobId": job,
                "timezone": tz,
            },
        )
        return data["token"]

    def test_health_and_auth(self):
        status, data = self.api("GET", "/health")
        self.assertEqual(status, 200)
        self.assertTrue(data["ok"])
        self.assertEqual(data["name"], "Dermo")
        self.assertTrue(data["robloxOffline"])

        status, data = self.api("GET", "/api/bootstrap")
        self.assertEqual(status, 401)
        self.assertFalse(data["ok"])
        status, data = self.api("GET", "/api/bootstrap", token="bad-token")
        self.assertEqual(status, 401)

        status, data = self.api("POST", "/api/join", body={"userId": 0, "username": "bad"})
        self.assertEqual(status, 400)
        status, data = self.api("POST", "/api/join", body={"userId": 1, "username": "bad name!"})
        self.assertEqual(status, 400)
        status, data = self.api("POST", "/api/join", body={"userId": 1, "username": "ok_user", "timezone": 99999})
        self.assertEqual(status, 200)
        self.assertTrue(data["token"])
        token = data["token"]
        self.ok("POST", "/api/leave", token=token, body={})
        status, _ = self.api("GET", "/api/bootstrap", token=token)
        self.assertEqual(status, 401)

    def test_friends_presence_and_profiles(self):
        a = self.join(1001, "Alice", "Алиса", place=10, job="job-A", tz=180)
        b = self.join(1002, "Bob", "Боб", place=10, job="job-A", tz=0)
        c = self.join(1003, "Carol", "Кэрол", place=20, job="job-C", tz=-60)

        # Add by userId and by username (offline resolves against joined users).
        data = self.ok("POST", "/api/friends/add", token=a, body={"userId": 1002})
        self.assertEqual(data["friend"]["id"], 1002)
        self.assertEqual([f["id"] for f in data["friends"]], [1002])
        data = self.ok("POST", "/api/friends/add", token=c, body={"name": "@alice"})
        self.assertEqual(data["friend"]["id"], 1001)
        status, data = self.api("POST", "/api/friends/add", token=a, body={"userId": 1001})
        self.assertEqual(status, 400)
        self.assertIn("себя", data["error"])
        status, data = self.api("POST", "/api/friends/add", token=a, body={"name": "NoSuchPlayer"})
        self.assertEqual(status, 404)
        # Idempotent duplicate add.
        data = self.ok("POST", "/api/friends/add", token=a, body={"userId": 1002})
        self.assertEqual(len(data["friends"]), 1)

        boot = self.ok("GET", "/api/bootstrap", token=a)
        self.assertEqual(boot["self"]["id"], 1001)
        self.assertEqual(boot["self"]["displayName"], "Алиса")
        self.assertIn(1001, boot["online"])
        self.assertIn(1002, boot["online"])
        self.assertIn(1003, boot["online"])
        self.assertIn(1002, boot["sameServer"])
        self.assertNotIn(1001, boot["sameServer"])
        self.assertNotIn(1003, boot["sameServer"])
        self.assertEqual(boot["cursor"], 0)

        # Profile uses stored data in offline mode and reports online/friend/sameServer.
        prof = self.ok("GET", "/api/profile?userId=1002", token=a)["profile"]
        self.assertEqual(prof["id"], 1002)
        self.assertEqual(prof["username"], "Bob")
        self.assertEqual(prof["displayName"], "Боб")
        self.assertTrue(prof["isFriend"])
        self.assertTrue(prof["online"])
        self.assertTrue(prof["sameServer"])
        self.assertIn("roblox.com/users/1002", prof["profileUrl"])
        self.assertFalse(prof["fetched"])
        status, _ = self.api("GET", "/api/profile?userId=bad", token=a)
        self.assertEqual(status, 400)

        # Presence update via poll changes same-server status.
        poll = self.ok("GET", "/api/poll?since=0&placeId=77&jobId=job-B&tz=-60", token=b)
        self.assertEqual(poll["online"], sorted(poll["online"]))
        self.assertIn(1001, poll["online"])
        boot_a = self.ok("GET", "/api/bootstrap", token=a)
        self.assertNotIn(1002, boot_a["sameServer"])

        # Remove friend.
        data = self.ok("POST", "/api/friends/remove", token=a, body={"userId": 1002})
        self.assertEqual(data["friends"], [])
        prof = self.ok("GET", "/api/profile?userId=1002", token=a)["profile"]
        self.assertFalse(prof["isFriend"])
        self.assertNotIn("bob", [f["username"].lower() for f in self.ok("GET", "/api/bootstrap", token=a)["friends"]])
        self.assertTrue(c)

    def test_messages_pings_edit_and_reactions(self):
        a = self.join(1001, "Alice", "Алиса", tz=180)
        b = self.join(1002, "Bob", "Боб", tz=0)
        c = self.join(1003, "Carol", "Кэрол", tz=0)
        self.ok("POST", "/api/friends/add", token=a, body={"userId": 1002})

        sent = self.ok(
            "POST",
            "/api/messages",
            token=a,
            body={"channel": "global", "text": "Привет **мир** @Bob @join @mytime"},
        )["message"]
        self.assertEqual(sent["author"]["id"], 1001)
        self.assertEqual(sent["meta"]["placeId"], 10)
        self.assertEqual(sent["meta"]["jobId"], "job1")
        self.assertEqual(sent["meta"]["timezone"], 180)
        self.assertEqual(sent["mentions"], [1002])
        self.assertEqual(sent["reactions"], {})
        self.assertIsNone(sent["editedAt"])

        poll_b = self.ok("GET", "/api/poll?since=0&placeId=10&jobId=job1&tz=0", token=b)
        self.assertEqual(poll_b["pings"]["total"], 1)
        self.assertEqual(poll_b["pings"]["byChannel"], {"global": 1})
        self.assertEqual(len(poll_b["events"]), 1)
        ev = poll_b["events"][0]
        self.assertEqual(ev["type"], "message")
        self.assertEqual(ev["payload"]["message"]["id"], sent["id"])
        cursor_b = poll_b["cursor"]

        # Carol does not get a ping for @Bob.
        poll_c = self.ok("GET", "/api/poll?since=0&placeId=10&jobId=job1&tz=0", token=c)
        self.assertEqual(poll_c["pings"]["total"], 0)

        read = self.ok("POST", "/api/pings/read", token=b, body={"channel": "global"})
        self.assertEqual(read["pings"]["total"], 0)
        self.assertEqual(self.ok("GET", "/api/bootstrap", token=b)["pings"]["total"], 0)

        # Editing permissions and event.
        status, _ = self.api("POST", "/api/messages/edit", token=b, body={"messageId": sent["id"], "text": "hack"})
        self.assertEqual(status, 403)
        edited = self.ok("POST", "/api/messages/edit", token=a, body={"messageId": sent["id"], "text": "Исправлено @Carol"})["message"]
        self.assertEqual(edited["text"], "Исправлено @Carol")
        self.assertIsNotNone(edited["editedAt"])
        self.assertEqual(edited["mentions"], [1003])
        poll_b2 = self.ok("GET", f"/api/poll?since={cursor_b}&placeId=10&jobId=job1&tz=0", token=b)
        types = [e["type"] for e in poll_b2["events"]]
        self.assertIn("message_edit", types)

        # Reactions toggle on/off and broadcast.
        status, data = self.api("POST", "/api/messages/react", token=b, body={"messageId": sent["id"], "emoji": "not-an-emoji"})
        self.assertEqual(status, 400)
        react = self.ok("POST", "/api/messages/react", token=b, body={"messageId": sent["id"], "emoji": "👍"})
        self.assertEqual(react["reactions"], {"👍": [1002]})
        history_b = self.ok("GET", "/api/history?channel=global&limit=10", token=b)
        self.assertEqual(history_b["messages"][-1]["reactions"], {"👍": [1002]})
        react_again = self.ok("POST", "/api/messages/react", token=b, body={"messageId": sent["id"], "emoji": "👍"})
        self.assertEqual(react_again["reactions"], {})
        self.ok("POST", "/api/messages/react", token=b, body={"messageId": sent["id"], "emoji": "❤️"})
        history_a = self.ok("GET", "/api/history?channel=global&limit=10", token=a)
        self.assertEqual(history_a["messages"][-1]["reactions"], {"❤️": [1002]})

        # History validation and empty message.
        status, _ = self.api("POST", "/api/messages", token=a, body={"channel": "global", "text": "   "})
        self.assertEqual(status, 400)
        status, _ = self.api("GET", "/api/history?channel=global", token=None)
        self.assertEqual(status, 401)
        empty = self.ok("GET", "/api/history?channel=dm:1001:1003&limit=10", token=c)
        self.assertEqual(empty["messages"], [])
        self.assertFalse(empty["hasMore"])

    def test_history_pagination(self):
        a = self.join(1001, "Alice")
        ids = []
        for i in range(1, 6):
            msg = self.ok("POST", "/api/messages", token=a, body={"channel": "global", "text": f"page {i}"})["message"]
            ids.append(msg["id"])
        page = self.ok("GET", "/api/history?channel=global&limit=2", token=a)
        self.assertEqual([m["id"] for m in page["messages"]], ids[3:5])
        self.assertTrue(page["hasMore"])
        page2 = self.ok("GET", f"/api/history?channel=global&limit=2&before={page['messages'][0]['id']}", token=a)
        self.assertEqual([m["id"] for m in page2["messages"]], ids[1:3])
        self.assertTrue(page2["hasMore"])
        page3 = self.ok("GET", f"/api/history?channel=global&limit=2&before={page2['messages'][0]['id']}", token=a)
        self.assertEqual([m["id"] for m in page3["messages"]], ids[0:1])
        self.assertFalse(page3["hasMore"])
        page_big = self.ok("GET", "/api/history?channel=global&limit=1000", token=a)
        self.assertEqual(len(page_big["messages"]), 5)
        self.assertFalse(page_big["hasMore"])

    def test_direct_messages_and_groups(self):
        a = self.join(1001, "Alice", "Алиса")
        b = self.join(1002, "Bob", "Боб")
        c = self.join(1003, "Carol", "Кэрол")
        self.ok("POST", "/api/friends/add", token=a, body={"userId": 1002})

        # DM only accessible to participants.
        dm_channel = "dm:1001:1002"
        dm = self.ok("POST", "/api/messages", token=a, body={"channel": dm_channel, "text": "Привет в DM @Bob"})["message"]
        self.assertEqual(dm["mentions"], [1002])
        poll_b = self.ok("GET", "/api/poll?since=0&placeId=10&jobId=job1&tz=0", token=b)
        self.assertEqual(poll_b["pings"]["byChannel"], {dm_channel: 1})
        self.assertTrue(any(e["channel"] == dm_channel and e["type"] == "message" for e in poll_b["events"]))
        self.assertEqual(self.ok("GET", "/api/bootstrap", token=b)["dms"][0]["id"], 1001)
        self.assertEqual(self.ok("GET", "/api/bootstrap", token=a)["dms"][0]["id"], 1002)
        status, _ = self.api("GET", f"/api/history?channel={dm_channel}", token=c)
        self.assertEqual(status, 403)
        status, _ = self.api("POST", "/api/messages", token=c, body={"channel": dm_channel, "text": "intrusion"})
        self.assertEqual(status, 403)
        status, _ = self.api("POST", "/api/messages", token=c, body={"channel": "dm:1003:1003", "text": "self"})
        self.assertEqual(status, 400)

        # Group validation and CRUD.
        status, data = self.api("POST", "/api/groups/create", token=a, body={"name": "  ", "memberIds": []})
        self.assertEqual(status, 400)
        status, data = self.api("POST", "/api/groups/create", token=a, body={"name": "Too big", "memberIds": list(range(3000, 3011))})
        self.assertEqual(status, 400)
        self.assertIn("10", data["error"])
        status, data = self.api("POST", "/api/groups/create", token=a, body={"name": "Not friend", "memberIds": [1003]})
        self.assertEqual(status, 400)
        created = self.ok("POST", "/api/groups/create", token=a, body={"name": "Отряд", "memberIds": [1002]})
        group = created["group"]
        gid = group["id"]
        self.assertTrue(gid.startswith("g"))
        self.assertEqual(group["ownerId"], 1001)
        self.assertEqual(sorted(m["id"] for m in group["members"]), [1001, 1002])
        self.assertEqual(len(created["groups"]), 1)
        # Member list de-duplicates self ids and repeated ids.
        group2 = self.ok("POST", "/api/groups/create", token=a, body={"name": "Second", "memberIds": [1002, 1002, 1001]})["group"]
        self.assertEqual(sorted(m["id"] for m in group2["members"]), [1001, 1002])

        status, _ = self.api("POST", "/api/groups/update", token=b, body={"groupId": gid, "name": "Hacked"})
        self.assertEqual(status, 403)
        updated = self.ok("POST", "/api/groups/update", token=a, body={"groupId": gid, "name": "Новое имя", "memberIds": [1002]})
        self.assertEqual(updated["group"]["name"], "Новое имя")
        self.assertEqual(len(updated["groups"]), 2)

        channel = "group:" + gid
        msg = self.ok("POST", "/api/messages", token=a, body={"channel": channel, "text": "Всем привет @Bob"})["message"]
        self.assertEqual(msg["mentions"], [1002])
        poll_b = self.ok("GET", "/api/poll?since=0&placeId=10&jobId=job1&tz=0", token=b)
        self.assertEqual(poll_b["pings"]["byChannel"].get(channel), 1)
        poll_c = self.ok("GET", "/api/poll?since=0&placeId=10&jobId=job1&tz=0", token=c)
        self.assertFalse(any(e["channel"] == channel for e in poll_c["events"]))
        status, _ = self.api("GET", f"/api/history?channel={channel}", token=c)
        self.assertEqual(status, 403)
        self.assertEqual(len(self.ok("GET", f"/api/history?channel={channel}", token=b)["messages"]), 1)

        # Member leaves.
        left_b = self.ok("POST", "/api/groups/leave", token=b, body={"groupId": gid})
        self.assertFalse(left_b["deleted"])
        self.assertEqual([g["id"] for g in left_b["groups"]], [group2["id"]])
        status, _ = self.api("GET", f"/api/history?channel={channel}", token=b)
        self.assertEqual(status, 403)
        # Owner deletes.
        left_a = self.ok("POST", "/api/groups/leave", token=a, body={"groupId": gid})
        self.assertTrue(left_a["deleted"])
        self.assertEqual([g["id"] for g in left_a["groups"]], [group2["id"]])
        status, _ = self.api("GET", f"/api/history?channel={channel}", token=a)
        self.assertEqual(status, 403)
        status, _ = self.api("POST", "/api/groups/leave", token=c, body={"groupId": group2["id"]})
        self.assertEqual(status, 403)
        self.assertTrue(b)

    def test_gameinfo_and_cors(self):
        a = self.join(1001, "Alice")
        info = self.ok("GET", "/api/gameinfo?placeId=42", token=a)["game"]
        self.assertEqual(info["placeId"], 42)
        self.assertEqual(info["name"], "Place 42")
        self.assertIn("roblox.com/games/42", info["url"])
        self.assertFalse(info["fetched"])
        status, _ = self.api("GET", "/api/gameinfo?placeId=0", token=a)
        self.assertEqual(status, 400)

        req = urllib.request.Request(self.base + "/health", method="OPTIONS")
        with urllib.request.urlopen(req, timeout=5) as resp:
            self.assertEqual(resp.status, 204)
            self.assertEqual(resp.headers.get("Access-Control-Allow-Origin"), "*")


if __name__ == "__main__":
    unittest.main(verbosity=2)
