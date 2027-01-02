#!/usr/bin/env python3
"""Test-only HTTP bridge used by tests/mock_roblox.lua (Lua has no HTTP client)."""
from __future__ import annotations

import json
import pathlib
import sys
import urllib.error
import urllib.request


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: http_bridge.py <dir>", file=sys.stderr)
        return 2
    directory = pathlib.Path(sys.argv[1])
    req = json.loads((directory / "req.json").read_text(encoding="utf-8"))
    method = str(req.get("method") or "GET").upper()
    url = str(req.get("url") or "")
    headers = req.get("headers") or {}
    body = req.get("body")
    if isinstance(body, str):
        data = body.encode("utf-8")
    elif isinstance(body, (dict, list)):
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    else:
        data = None
    try:
        request = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(request, timeout=8) as resp:
                status = resp.status
                text = resp.read().decode("utf-8", "replace")
        except urllib.error.HTTPError as exc:
            status = exc.code
            try:
                text = exc.read().decode("utf-8", "replace")
            finally:
                exc.close()
        out = {
            "Success": 200 <= status < 300,
            "StatusCode": status,
            "Body": text,
            "Headers": {},
        }
    except Exception as exc:  # connection refused, bad URL, timeout, ...
        out = {
            "Success": False,
            "StatusCode": 0,
            "Body": "",
            "StatusMessage": str(exc),
        }
    (directory / "resp.json").write_text(json.dumps(out, ensure_ascii=False), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
