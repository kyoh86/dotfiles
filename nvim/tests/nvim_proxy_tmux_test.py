"""Exercise tmux paste against two real editors, independently of the user's services."""
from contextlib import ExitStack
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import socket
import subprocess
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import ProxyHandler, Request, build_opener


ROOT = Path(__file__).resolve().parents[2]
PASTE = ROOT / "dotfiles-tool/bin/tmux-paste-from-nvim-register"


def wait_for(check):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if check():
            return
        time.sleep(0.05)
    raise AssertionError(f"Timed out waiting for {check}")


def run_test(tmp, stack):
    binary = tmp / "nvim-proxy"
    subprocess.run(["go", "build", "-o", binary, "./nvim-proxy"],
                   cwd=ROOT / "dotfiles-tool", check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    for tool in ["nvim", "tmux", "jq", "curl"]:
        (tmp / tool).symlink_to(shutil.which(tool))
    (tmp / PASTE.name).symlink_to(PASTE)
    env = dict(PATH=f"{tmp}:/usr/bin:/bin", HOME=str(tmp), XDG_RUNTIME_DIR=str(tmp),
               SHELL="/bin/sh", TERM="xterm")
    http = build_opener(ProxyHandler({}))

    def getreg(pid, register="a"):
        req = Request(f"http://127.0.0.1:{port}/getreg", json.dumps({"register": register}).encode(),
                      {"Content-Type": "application/json", "X-Nvim-Pid": str(pid)})
        try:
            with http.open(req, timeout=3) as res:
                return res.status, json.load(res)["value"]
        except HTTPError as exc:
            return exc.code, None
        except URLError:
            return None, None

    def tmux(*args, check=True):
        return subprocess.run(["tmux", "-S", tmp / "tmux.sock", "-f", "/dev/null", *args],
                              env=env, capture_output=True, text=True, check=check).stdout.strip()

    def start_proxy():
        proc = subprocess.Popen([binary, "-port", port], env=env)

        def stop():
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=3)

        stack.callback(stop)
        return proc

    stack.callback(lambda: tmux("kill-server", check=False))
    editors = {}
    for session in ("first", "second"):
        tmux("new-session", "-d", "-s", session, "-e", f"NVIM_PROXY_GETREG_PORT={port}", "cat")
        address = tmp / f"{session}.sock"
        command = ["nvim", "--headless", "-u", "NONE", "-i", "NONE", "--listen", str(address),
                   "--cmd", "set rtp^=" + str(ROOT / "nvim"),
                   "-c", "runtime plugin/nvim-proxy.lua",
                   "-c", f"call setreg('a', '{session}')",
                   "-c", "call setreg('b', ['一行目', '二行目'], 'V')"]
        tmux("split-window", "-d", "-t", session, "exec " + shlex.join(command))
        wait_for(lambda: tmux("show-env", "-t", session, "NVIM_PID", check=False).startswith("NVIM_PID="))
        editors[session] = tmux("show-env", "-t", session, "NVIM_PID").split("=")[1]

    tmux("source-file", str(ROOT / "tmux/clip.conf"))

    def verify_paste(session):
        wait_for(lambda: getreg(editors[session]) == (200, session))
        def pasted_count():
            return tmux("capture-pane", "-p", "-t", session).count(session)

        before = pasted_count()
        tmux("run-shell", "-t", session, "#{E:@paste_from_nvim_register} a")
        assert tmux("show-buffer") == session
        wait_for(lambda: pasted_count() > before)
        other = "first" if session == "second" else "second"
        assert session not in tmux("capture-pane", "-p", "-t", other)

    proxy = start_proxy()  # Editors started before the proxy must also connect.
    for session in editors:
        verify_paste(session)
    assert getreg(editors["first"], "b") == (200, "一行目\n二行目\n")
    assert getreg("", "a")[0] == 400
    assert getreg(editors["first"], "invalid")[0] == 400

    proxy.kill()  # Reclaim the socket and reconnect both existing editors.
    proxy.wait(timeout=3)
    start_proxy()
    for session in editors:
        verify_paste(session)

    subprocess.run(["nvim", "--server", tmp / "first.sock", "--remote-send", "<Cmd>qa!<CR>"],
                   env=env, check=True)
    wait_for(lambda: getreg(editors["first"])[0] == 404)
    verify_paste("second")
    # With the trial disabled the tmux helper must still honor the legacy URL.
    tmux("set-env", "-t", "second", "-u", "NVIM_PROXY_GETREG_PORT")
    tmux("set-env", "-t", "second", "NVIM_PROXY_URL", f"http://127.0.0.1:{port}")
    tmux("delete-buffer")
    verify_paste("second")
    os.kill(int(editors["second"]), signal.SIGKILL)
    wait_for(lambda: getreg(editors["second"])[0] == 404)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp, ExitStack() as stack:
        run_test(Path(tmp), stack)
    print("PASS: tmux register routing, reconnection and disconnect cleanup")
