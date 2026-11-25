"""Exercise tmux and zsh operations against two isolated editors."""
from contextlib import ExitStack, contextmanager
import base64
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
OPEN = ROOT / "dotfiles-tool/bin/tmux-open-in-nvim"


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
    focus = tmp / "tmux-smart-focus"
    subprocess.run(["go", "build", "-o", focus, "."], cwd=ROOT / "dotfiles-tool/tmux-smart-focus", check=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    for tool in ["nvim", "tmux", "jq", "curl"]:
        (tmp / tool).symlink_to(shutil.which(tool))
    (tmp / PASTE.name).symlink_to(PASTE)
    (tmp / COPY.name).symlink_to(COPY)
    (tmp / CAPTURE.name).symlink_to(CAPTURE)
    (tmp / OPEN.name).symlink_to(OPEN)
    gh = tmp / "gh"
    issue = {"title": "Fixture issue", "state": "OPEN", "url": "https://github.com/owner/repo/issues/192"}
    gh.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "$HOME/gh-args"\n' +
                  shlex.join(["printf", "%s\n", json.dumps(issue)]) + "\n")
    gh.chmod(0o755)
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

    def verify_zsh():
        zdot = tmp / "zdot"
        zdot.mkdir()
        parts = ROOT / "zsh/part"
        (zdot / ".zshrc").write_text("\n".join(
            "source " + shlex.quote(str(parts / part))
            for part in ("nvim_proxy.zsh", "zsh_history.zsh", "zsh_prompt.zsh", "zsh_notify_done.zsh")))
        special = "editor's $HOME\nsecond line"
        for session in editors:
            setup = f"""let $GUISE_ADDRESS = 'guise-{session}'
let $EDITOR = 'editor-{session}'
let $VISUAL = 'visual-{session}'
let $NVIM_PROXY_SAMPLE = {json.dumps(special)}
let $NVIM_PROXY_UNSET = ''
let g:proxy_test_events = []
autocmd User Kyoh86TermNotifReceived:* call add(g:proxy_test_events, expand('<amatch>'))"""
            nvim_eval(session, f"execute({json.dumps(setup)})")

        for session in editors:
            pid = editors[session]
            shell_env = dict(env, NVIM_PID=pid, ZDOTDIR=str(zdot), TERM="dumb",
                             NVIM_PROXY_URL=f"http://127.0.0.1:{port}", NVIM_PROXY_GETREG_PORT="1")
            commands = []
            if session == "second":
                shell_env.update(NVIM_PROXY_GO_PORT=port, NVIM_PROXY_URL="http://127.0.0.1:1")
                commands.extend([
                    "nvim_proxy_import_env NVIM_PROXY_SAMPLE || exit 31",
                    'print -rn -- "$NVIM_PROXY_SAMPLE" > "$HOME/imported-sample"',
                    "NVIM_PROXY_SAMPLE=original",
                    "nvim_proxy_import_env --require-all NVIM_PROXY_SAMPLE NVIM_PROXY_UNSET && exit 32",
                    '[[ $NVIM_PROXY_SAMPLE == original ]] || exit 33',
                ])
            failed = f"print -r -- '完了 {session}' >/dev/null; (exit 23)"
            commands.extend([
                f'[[ $GUISE_ADDRESS == guise-{session} && $EDITOR == editor-{session} && $VISUAL == visual-{session} && $REACT_EDITOR == $EDITOR ]] || exit 34',
                failed, "true", "exit 0",
            ])
            shell = subprocess.run(["zsh", "-di"], input="\n".join(commands) + "\n", text=True,
                                   env=shell_env, capture_output=True, timeout=15)
            assert shell.returncode == 0, (session, shell.returncode, shell.stderr)
            events = nvim_eval(session, "g:proxy_test_events")
            for code, command in [(23, failed), (0, "true")]:
                encoded = base64.urlsafe_b64encode(command.encode()).decode().rstrip("=")
                event = f"Kyoh86TermNotifReceived:precmd:{code}::{encoded}"
                assert event in events
                if code:
                    other = "first" if session == "second" else "second"
                    assert event not in nvim_eval(other, "g:proxy_test_events")

        assert (tmp / "imported-sample").read_text() == special
        pid = editors["second"]
        url = f"http://127.0.0.1:{port}/env?name=EDITOR&names=VISUAL,EDITOR&name=bad-name"
        with http.open(Request(url, headers={"X-Nvim-Pid": pid}), timeout=3) as response:
            assert json.load(response) == {"env": {"EDITOR": "editor-second", "VISUAL": "visual-second"}}
        assert request(pid, "env", {"names": ["NVIM_PROXY_SAMPLE"]})[0] == 403
        assert request(pid, "env", {"names": [None, "bad-name"]}) == (200, {"env": {}})
        assert request(pid, "env", {})[0] == 400
        assert request(pid, "notify", {"event": "invalid event"})[0] == 400

    @contextmanager
    def control_client(session):
        with subprocess.Popen(["tmux", "-S", tmp / "tmux.sock", "-C", "attach", "-t", session],
                              stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, env=env) as client:
            try:
                wait_for(lambda: tmux("list-clients", "-t", session, "-F", "#{client_name}"))
                yield tmux("list-clients", "-t", session, "-F", "#{client_name}")
            finally:
                client.communicate(b"detach-client\n", timeout=3)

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
    tmux("source-file", str(ROOT / "tmux/pane.conf"))
    tmux("set-env", "-g", "PATH", env["PATH"])
    tmux("set-option", "-g", "@smart_focus", str(focus))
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
        with control_client(session) as name:
            tmux("send-keys", "-K", "-c", name, "C-q", "`")
            wait_for(lambda: nvim_eval(session, "bufname()").startswith(f"tmux://{pane}/"))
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

    def verify_open():
        cwd = tmp / "open files"
        cwd.mkdir()
        selected = cwd / "selected file.txt"
        cursor_file = cwd / "under-cursor.txt"
        selected.touch()
        cursor_file.touch()
        cmd = shlex.join(["printf", "%s\n", selected.name, "next: " + cursor_file.name]) + "; exec cat"
        pane = tmux("new-window", "-dP", "-F", "#{pane_id}", "-t", "second", "-c", str(cwd), cmd)
        wait_for(lambda: selected.name in tmux("capture-pane", "-p", "-t", pane))
        first_buffer = nvim_eval("first", "bufname()")
        windows = nvim_eval("second", "winnr('$')")
        tmux("copy-mode", "-t", pane)
        for action in ("history-top", "start-of-line", "begin-selection", "end-of-line"):
            tmux("send-keys", "-t", pane, "-X", action)
        tmux("send-keys", "-t", pane, "-X", "copy-pipe-and-cancel", "TMUX_PANE=#{pane_id} tmux-open-in-nvim file right")
        wait_for(lambda: nvim_eval("second", "expand('%:p')") == str(selected))
        assert nvim_eval("second", "winnr('$')") == windows + 1
        tmux("copy-mode", "-t", pane)
        for action in ("history-top", "cursor-down", "end-of-line", "cursor-left"):
            tmux("send-keys", "-t", pane, "-X", action)
        tabs = nvim_eval("second", "tabpagenr('$')")
        tmux("run-shell", "-t", pane, f"TMUX_PANE={pane} {OPEN.name} file tab </dev/null")
        assert nvim_eval("second", "expand('%:p')") == str(cursor_file)
        assert nvim_eval("second", "tabpagenr('$')") == tabs + 1
        assert nvim_eval("first", "bufname()") == first_buffer
        tmux("kill-pane", "-t", pane)
        for payload, expected in [
            ({"target": "owner/repo#192"}, ["issue", "view", "--repo", "owner/repo", "--web", "192"]),
            ({"line": "日本語日本語日本語日本語 other/file owner/repo", "cursor_col": 37},
             ["repo", "view", "--web", "owner/repo"]),
        ]:
            assert request(editors["second"], "open", {"kind": "extra", **payload}) == (200, {"ok": True})
            log = tmp / "gh-args"
            wait_for(lambda: log.exists() and log.read_text().splitlines() == expected)
        assert request(editors["second"], "open", {"kind": "other"})[0] == 400
        assert request(editors["second"], "open", {"kind": "file", "split": "other"})[0] == 400
        tabs = nvim_eval("second", "tabpagenr('$')")
        assert request(editors["second"], "open", {"kind": "file", "target": "owner/repo#192", "split": "tab"})[0] == 200
        wait_for(lambda: nvim_eval("second", "bufname()") == "github-view://" + issue["url"])
        assert nvim_eval("second", "tabpagenr('$')") == tabs + 1

    def verify_focus():
        # Start another editor in the same session so the session PID changes.
        address = tmp / "peer.sock"
        command = ["nvim", "--headless", "-u", "NONE", "-i", "NONE", "--listen", str(address),
                   "--cmd", "set rtp^=" + str(ROOT / "nvim"), "-c", "runtime plugin/nvim-proxy.lua"]
        peer = tmux("new-window", "-dP", "-F", "#{pane_id}", "-t", "second", "exec " + shlex.join(command))
        peer_pid = tmux("display-message", "-p", "-t", peer, "#{pane_pid}")
        wait_for(lambda: tmux("show-env", "-t", "second", "NVIM_PID") == f"NVIM_PID={peer_pid}")
        tmux("set-env", "-t", "second", "NVIM_SERVER_NAME", str(address))
        nvim_eval("peer", "execute('split | wincmd j')")
        nvim_eval("second", "execute('split')")
        source = tmux("display-message", "-p", "-t", "second:.0", "#{pane_id}")
        peer_win = nvim_eval("peer", "win_getid()")

        def enter_from_above():
            nvim_eval("second", "execute('wincmd j')")
            assert nvim_eval("second", "winnr()") == 2
            tmux("select-pane", "-t", source)
            with control_client("second") as name:
                tmux("send-keys", "-K", "-c", name, "C-w", "j")
                wait_for(lambda: tmux("display-message", "-p", "-t", "second", "#{pane_id}") == editor_panes["second"])
                wait_for(lambda: nvim_eval("second", "winnr()") == 1)

        enter_from_above()
        assert nvim_eval("peer", "win_getid()") == peer_win
        assert request(editors["second"], "focus-edge", {"direction": "other"})[0] == 400
        # Outside the trial the same binding still uses the direct Neovim socket.
        tmux("set-env", "-u", "-t", "second", "NVIM_PROXY_GO_PORT")
        tmux("set-env", "-t", "second", "NVIM_SERVER_NAME", str(tmp / "second.sock"))
        enter_from_above()
        tmux("set-env", "-t", "second", "NVIM_PROXY_GO_PORT", port)
        tmux("set-option", "-p", "-t", peer, "remain-on-exit", "on")
        subprocess.run(["nvim", "--server", address, "--remote-send", "<Cmd>qa!<CR>"], env=env, check=True)
        wait_for(lambda: tmux("display-message", "-p", "-t", peer, "#{pane_dead}:#{@nvim_proxy_pid}") == "1:")
        tmux("kill-pane", "-t", peer)
        tmux("set-env", "-u", "-t", "second", "NVIM_SERVER_NAME")
        tmux("set-env", "-t", "second", "NVIM_PID", editors["second"])
        tmux("select-pane", "-t", source)

    def verify_dirty_status():
        # Both editors here run with -u NONE and only the Lua proxy plugin.
        directory = tmp / "my repo"
        sibling = tmp / "my repo-other"
        directory.mkdir()
        sibling.mkdir()
        files = [directory / "one", sibling / "outside", directory / "two"]
        commands = ["set hidden"]
        for file in files:
            commands += [f"execute 'edit ' .. fnameescape({json.dumps(str(file))})", "call setline(1, 'unsaved')"]
        commands += ["enew", "setlocal buftype=nofile", "call setline(1, 'scratch')"]
        nvim_eval("first", f"execute({json.dumps(commands)})")
        query = {"dir": str(directory) + "/", "mode": "status"}
        assert request(editors["first"], "dirty-bufs", query) == (200, {"files": ["one", "two"], "total": 2, "truncated": False})
        assert request(editors["first"], "dirty-bufs", {**query, "limit": 1}) == (200, {"files": ["one"], "total": 2, "truncated": True})
        empty = request(editors["first"], "dirty-bufs", {**query, "limit": 0})
        assert empty == (200, {"files": [], "total": 2, "truncated": True}), empty
        empty = request(editors["second"], "dirty-bufs", query)
        assert empty == (200, {"files": [], "total": 0, "truncated": False}), empty
        assert request(editors["first"], "dirty-bufs", {"mode": "status"})[0] == 400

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
    verify_open()
    verify_focus()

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
    verify_zsh()
    verify_dirty_status()

    # A stalled editor loses its channel at the RPC deadline. Only it reconnects.
    marker = tmp / "first-busy"
    stall = f"lua vim.fn.writefile({{}}, {json.dumps(str(marker))}); vim.uv.sleep(4000)"
    with subprocess.Popen(["nvim", "--server", tmp / "first.sock", "--remote-expr", f"execute({json.dumps(stall)})"],
                          env=env, stdout=subprocess.DEVNULL) as busy:
        wait_for(marker.exists)
        stalled = getreg(pid)
        assert stalled[0] == 502, (pid, stalled)
        wait_for(lambda: getreg(pid)[0] == 404)
        assert getreg(editors["second"], "c") == (200, "alpha\nend of selection\n")
        assert busy.wait(timeout=5) == 0
    wait_for(lambda: getreg(pid, "d") == (200, "legacy"))

    subprocess.run(["nvim", "--server", tmp / "first.sock", "--remote-send", "<Cmd>qa!<CR>"],
                   env=env, check=True)
    wait_for(lambda: getreg(editors["first"])[0] == 404)
    assert request(pid, "setreg", {"register": "c", "value": "stale"})[0] == 404
    assert request(pid, "scratch", {"text": "stale"})[0] == 404
    assert request(pid, "open", {"kind": "file", "target": "stale.txt"})[0] == 404
    assert request(pid, "focus-edge", {"direction": "j"})[0] == 404
    assert request(pid, "env", {"names": ["EDITOR"]})[0] == 404
    assert request(pid, "notify", {"event": "UserEvent"})[0] == 404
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
    print("PASS: tmux and zsh routing, environment imports, command notifications, reconnection and disconnect cleanup")
