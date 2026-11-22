"""Exercise tmux register and scrollback operations against two isolated editors."""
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
COPY = ROOT / "dotfiles-tool/bin/tmux-copy-to-nvim-register"
CAPTURE = ROOT / "dotfiles-tool/bin/tmux-capture-pane-to-nvim"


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
    (tmp / COPY.name).symlink_to(COPY)
    (tmp / CAPTURE.name).symlink_to(CAPTURE)
    env = dict(PATH=f"{tmp}:/usr/bin:/bin", HOME=str(tmp), XDG_RUNTIME_DIR=str(tmp),
               SHELL="/bin/sh", TERM="xterm")
    http = build_opener(ProxyHandler({}))

    def request(pid, method, body):
        req = Request(f"http://127.0.0.1:{port}/{method}", json.dumps(body).encode(),
                      {"Content-Type": "application/json", "X-Nvim-Pid": str(pid)})
        try:
            with http.open(req, timeout=3) as res:
                return res.status, json.load(res)
        except HTTPError as exc:
            return exc.code, None
        except (URLError, ConnectionError):
            return None, None

    def getreg(pid, register="a"):
        status, body = request(pid, "getreg", {"register": register})
        return status, body["value"] if body is not None else None

    def tmux(*args, check=True):
        return subprocess.run(["tmux", "-S", tmp / "tmux.sock", "-f", "/dev/null", *args],
                              env=env, capture_output=True, text=True, check=check).stdout.strip()

    def nvim_eval(session, expr):
        return json.loads(subprocess.check_output(
            ["nvim", "--server", tmp / f"{session}.sock", "--remote-expr", f"json_encode({expr})"], env=env))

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
    editor_panes = {}
    for session in ("first", "second"):
        setting = "NVIM_PROXY_GETREG_PORT" if session == "first" else "NVIM_PROXY_GO_PORT"
        tmux("new-session", "-d", "-s", session, "-e", f"{setting}={port}", "cat")
        address = tmp / f"{session}.sock"
        command = ["nvim", "--headless", "-u", "NONE", "-i", "NONE", "--listen", str(address),
                   "--cmd", "set rtp^=" + str(ROOT / "nvim"),
                   "-c", "runtime plugin/nvim-proxy.lua",
                   "-c", f"call setreg('a', '{session}')",
                   "-c", "call setreg('b', ['一行目', '二行目'], 'V')"]
        editor_panes[session] = tmux("split-window", "-dP", "-F", "#{pane_id}", "-t", session,
                                     "exec " + shlex.join(command))
        wait_for(lambda: tmux("show-env", "-t", session, "NVIM_PID", check=False).startswith("NVIM_PID="))
        editors[session] = tmux("show-env", "-t", session, "NVIM_PID").split("=")[1]

    tmux("source-file", str(ROOT / "tmux/clip.conf"))
    tmux("source-file", str(ROOT / "tmux/scroll.conf"))
    tmux("set-option", "-g", "prefix", "C-q")

    def verify_capture(session, other):
        previous = tmux("display-message", "-p", "-t", session, "#{pane_id}")
        other_tabs = nvim_eval(other, "tabpagenr('$')")
        cwd = tmp / f"work {session}"
        cwd.mkdir()
        start, end = f"$ capture-{session}", "colored output"
        cmd = "; ".join((
            shlex.join(["printf", "%s\n", start]),
            """awk 'BEGIN {for (i=1; i<=12000; i++) printf "scrollback row %06d: content\\n", i}'""",
            "printf '\\033[31mcolored output\\033[0m\\n'",
            "exec cat",
        ))
        pane = tmux("split-window", "-hP", "-F", "#{pane_id}", "-t", session, "-c", str(cwd), cmd)
        wait_for(lambda: end in tmux("capture-pane", "-p", "-t", pane))
        assert start not in tmux("capture-pane", "-p", "-t", pane)
        # An attached control client dispatches the actual prefix binding.
        with subprocess.Popen(["tmux", "-S", tmp / "tmux.sock", "-C", "attach", "-t", session],
                              stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, env=env) as client:
            try:
                wait_for(lambda: tmux("list-clients", "-t", session, "-F", "#{client_name}"))
                name = tmux("list-clients", "-t", session, "-F", "#{client_name}")
                tmux("send-keys", "-K", "-c", name, "C-q", "`")
                wait_for(lambda: nvim_eval(session, "bufname()").startswith(f"tmux://{pane}/"))
            finally:
                client.communicate(b"detach-client\n", timeout=3)
        assert nvim_eval(session, "&buftype") == "terminal"
        assert nvim_eval(session, "&filetype") == "tmux-capture"
        assert Path(nvim_eval(session, "getcwd()")).resolve() == cwd.resolve()
        lines = nvim_eval(session, "getline(1, '$')")
        assert start in lines and end in lines
        assert lines.index(start) + 1 in nvim_eval(session, "b:tmux_capture_command_lines")
        assert nvim_eval(other, "tabpagenr('$')") == other_tabs
        assert tmux("display-message", "-p", "-t", session, "#{pane_id}") == editor_panes[session]
        tmux("kill-pane", "-t", pane)
        tmux("select-pane", "-t", previous)

    def verify_copy(session, lines):
        cmd = shlex.join(["printf", "%s\n", *lines]) + "; exec cat"
        pane = tmux("new-window", "-dP", "-F", "#{pane_id}", "-t", session, cmd)
        wait_for(lambda: lines[-1] in tmux("capture-pane", "-p", "-t", pane))
        tmux("copy-mode", "-t", pane)
        for action in ("history-top", "start-of-line", "begin-selection", "cursor-down", "end-of-line"):
            tmux("send-keys", "-t", pane, "-X", action)
        tmux("send-keys", "-t", pane, "-X", "copy-pipe-and-cancel", f"{COPY.name} c")
        wait_for(lambda: getreg(editors[session], "c") == (200, "\n".join(lines) + "\n"))
        tmux("kill-pane", "-t", pane)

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
    verify_copy("second", ["alpha", "end of selection"])
    assert getreg(editors["first"], "c") == (200, "")
    # Under the old read-only opt-in, capture must use the legacy URL.
    tmux("set-env", "-t", "first", "NVIM_PROXY_GETREG_PORT", "1")
    tmux("set-env", "-t", "first", "NVIM_PROXY_URL", f"http://127.0.0.1:{port}")
    verify_capture("first", "second")
    tmux("set-env", "-t", "first", "NVIM_PROXY_GO_PORT", port)
    verify_copy("first", ["bravo", "another selection"])
    assert getreg(editors["second"], "c") == (200, "alpha\nend of selection\n")
    verify_capture("second", "first")

    pid = editors["first"]
    tabs = nvim_eval("first", "tabpagenr('$')")
    for body in ({}, {"text": None}, {"text": 1}):
        assert request(pid, "scratch", body)[0] == 400
    assert nvim_eval("first", "tabpagenr('$')") == tabs
    previous = tmux("display-message", "-p", "-t", "first", "#{pane_id}")
    assert request(pid, "scratch", {"text": "", "format": 1}) == (200, {"ok": True})
    assert nvim_eval("first", "[&buftype, getline(1, '$')]") == ["nofile", [""]]
    tmux("select-pane", "-t", previous)

    def copy_stdin(value, **settings):
        subprocess.run([COPY, "d"], input=value.encode(), check=True,
                       env={**env, "NVIM_PID": pid, **settings})

    # Exercise stdin above the OS's single-argument size and preserve final newlines.
    selection = ('本文 "quoted"\\n\t' * 17000) + "\n\n"
    copy_stdin(selection, NVIM_PROXY_GO_PORT=port)
    assert getreg(pid, "d") == (200, selection)
    assert nvim_eval("first", "getregtype('d')") == "v"
    for body in ({"register": "d"}, {"register": "d", "value": None},
                 {"register": "d", "value": 1}, {"register": "invalid", "value": ""}):
        assert request(pid, "setreg", body)[0] == 400
    assert getreg(pid, "d") == (200, selection)
    assert request(pid, "setreg", {"register": "d", "value": ""}) == (200, {"ok": True})
    assert getreg(pid, "d") == (200, "")
    assert request(pid, "setreg", {"register": "D", "value": "one"}) == (200, {"ok": True})
    assert request(pid, "setreg", {"register": "D", "value": "two"}) == (200, {"ok": True})
    assert getreg(pid, "d") == (200, "onetwo")
    # The original read-only opt-in continues to send writes to NVIM_PROXY_URL.
    copy_stdin("legacy", NVIM_PROXY_GETREG_PORT="1", NVIM_PROXY_URL=f"http://127.0.0.1:{port}")
    assert getreg(pid, "d") == (200, "legacy")

    proxy.kill()  # Reclaim the socket and reconnect both existing editors.
    proxy.wait(timeout=3)
    start_proxy()
    for session in editors:
        verify_paste(session)

    subprocess.run(["nvim", "--server", tmp / "first.sock", "--remote-send", "<Cmd>qa!<CR>"],
                   env=env, check=True)
    wait_for(lambda: getreg(editors["first"])[0] == 404)
    assert request(pid, "setreg", {"register": "c", "value": "stale"})[0] == 404
    assert request(pid, "scratch", {"text": "stale"})[0] == 404
    assert getreg(editors["second"], "c") == (200, "alpha\nend of selection\n")
    verify_paste("second")
    # With the trial disabled the tmux helper must still honor the legacy URL.
    tmux("set-env", "-t", "second", "-u", "NVIM_PROXY_GO_PORT")
    tmux("set-env", "-t", "second", "NVIM_PROXY_URL", f"http://127.0.0.1:{port}")
    tmux("delete-buffer")
    verify_paste("second")
    os.kill(int(editors["second"]), signal.SIGKILL)
    wait_for(lambda: getreg(editors["second"])[0] == 404)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp, ExitStack() as stack:
        run_test(Path(tmp), stack)
    print("PASS: tmux register and scrollback routing, reconnection and disconnect cleanup")
