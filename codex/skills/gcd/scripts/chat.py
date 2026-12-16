"""Start or find a resumable Codex chat in a selected gogh worktree."""

import argparse
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path


class AppServer:
    def __init__(self, process):
        self.process = process
        self.request_id = 0

    def send(self, message):
        self.process.stdin.write(json.dumps(message) + "\n")
        self.process.stdin.flush()

    def request(self, method, params):
        self.request_id += 1
        self.send({"id": self.request_id, "method": method, "params": params})
        for line in self.process.stdout:
            reply = json.loads(line)
            if reply.get("id") != self.request_id:
                continue
            if "error" in reply:
                raise RuntimeError(f"{method}: {reply['error']['message']}")
            return reply["result"]
        raise RuntimeError(f"Codex app-server closed before answering {method}")


def start_chat(server, cwd):
    thread = server.request("thread/start", {"cwd": str(cwd)})["thread"]
    if Path(thread["cwd"]) != cwd:
        raise RuntimeError(f"Codex started the thread in {thread['cwd']}, expected {cwd}")
    # Naming materializes an empty thread so another client can resume it.
    server.request("thread/name/set", {"threadId": thread["id"], "name": str(cwd)})
    print(f"/resume {thread['id']}")


def list_chats(server, cwd, cursor):
    page = server.request("thread/list", {
        "cwd": str(cwd),
        "cursor": cursor,
        "limit": 15,
        "sortKey": "updated_at",
        "currentAccountOnly": True,
        "modelProviders": [],
        "sourceKinds": ["cli", "vscode", "appServer", "exec", "subAgentThreadSpawn"],
    })
    chats = []
    for thread in page["data"]:
        chats.append({
            "id": thread["id"],
            "title": thread.get("name") or thread.get("agentNickname"),
            "preview": thread["preview"][:100],
            "updatedAt": datetime.fromtimestamp(thread["updatedAt"], timezone.utc).isoformat(),
        })
    print(json.dumps({"chats": chats, "nextCursor": page["nextCursor"]}, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    actions.add_parser("start").add_argument("worktree", type=Path)
    listing = actions.add_parser("list")
    listing.add_argument("worktree", type=Path)
    listing.add_argument("--cursor")
    args = parser.parse_args()
    cwd = args.worktree.resolve(strict=True)
    if not cwd.is_dir():
        parser.error(f"expected a directory: {cwd}")

    with subprocess.Popen(
        ["codex", "app-server", "--stdio"], cwd=cwd,
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, encoding="utf-8",
    ) as process:
        server = AppServer(process)
        try:
            server.request("initialize", {"clientInfo": {"name": "gogh-chat", "version": "1"}})
            server.send({"method": "initialized"})
            if args.action == "start":
                start_chat(server, cwd)
            else:
                list_chats(server, cwd, args.cursor)
        finally:
            process.stdin.close()


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError) as error:
        sys.exit(str(error))
