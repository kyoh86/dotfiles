"""Exercise :NvimProxyInstall and the default ports in two fresh tmux sessions."""
from contextlib import ExitStack, contextmanager
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import plistlib
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import build_opener, ProxyHandler, Request

ROOT = Path(__file__).resolve().parents[2]
HTTP = build_opener(ProxyHandler({}))


def wait_for(check, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            result = check()
            if result:
                return result
        except (URLError, ConnectionError):
            pass
        time.sleep(0.1)
    raise AssertionError(f"timed out waiting for {check}")


def verify_mcp_tools(mcp, api, headers, sessions, tmp, run):
    def tool(tool_name, session="first", **options):
        reply, _ = mcp("tools/call", {"name": tool_name, "arguments": {"tmux_session": session, **options}}, 3)
        result = reply["result"]
        assert not result.get("isError"), result
        payload = result["structuredContent"]
        assert json.loads(result["content"][0]["text"]) == payload
        return payload

    definitions = mcp("tools/list", {}, 4)[0]["result"]["tools"]
    assert {t["name"] for t in definitions} == {
        "nvim_instances", "nvim_buffers", "nvim_reload_buffer", "nvim_get_buffer_content",
        "nvim_save_buffer", "nvim_open_file", "nvim_current_buffer", "nvim_cwd",
        "nvim_current_selection", "nvim_list_items", "nvim_diagnostics", "help_query",
    }
    contract = {tool["name"]: tool for tool in json.loads((ROOT / "dotfiles-tool/nvim-proxy/tools.json").read_text())}
    for public in definitions:
        definition = contract[public["name"]]
        expected = definition["inputSchema"]
        expected.setdefault("properties", {})["tmux_session"] = {"type": "string", "minLength": 1}
        expected.setdefault("required", []).append("tmux_session")
        assert public["inputSchema"] == expected and public["outputSchema"] == definition["outputSchema"], public["name"]
    for name, (pid, address) in sessions.items():
        instances = tool("nvim_instances", name)["instances"]
        assert len(instances) == 2 and [i["pid"] for i in instances if i.get("current")] == [int(pid)]
        assert tool("nvim_cwd", name)["cwd"] == str(tmp)
        dirty = tool("nvim_buffers", name, dir=str(tmp), modifiedOnly=True)["buffers"]
        assert [Path(b["name"]).name for b in dirty] == [f"{name}.txt"] and dirty[0]["modified"]
    # File changes, visual marks, diagnostics and lists belong to the second editor.
    target = sessions["second"][1]
    def edit(expr):
        return run(["nvim", "--server", target, "--remote-expr", expr])
    changed = tool("nvim_current_buffer", "second")["bufnr"]
    edit("""luaeval("vim.api.nvim_buf_set_lines(0,0,-1,false,{'日本語','two','three'})")""")
    content = tool("nvim_get_buffer_content", "second", bufnr=changed, start=2, limit=1)
    assert (content["lines"], content["total"], content["end"], content["truncated"]) == (["two"], 2, 3, True)
    assert tool("nvim_reload_buffer", "second", bufnr=changed)["reason"] == "modified"
    assert tool("nvim_save_buffer", "second", bufnr=changed)["saved"]
    disk = tmp / "second.txt"
    assert disk.read_text() == "日本語\ntwo\nthree\n"
    edit("execute('normal! gg0vl' .. nr2char(27))")
    assert tool("nvim_current_selection", "second")["text"] == "日本"
    disk.write_text("from disk\n")
    edit("execute('set autoread')")
    assert tool("nvim_reload_buffer", "second", name="second.txt")["reloaded"]
    assert tool("nvim_get_buffer_content", "second", name="second.txt")["lines"] == ["from disk"]
    side = tmp / "nested/second.txt"
    side.parent.mkdir()
    side.write_text("side\n")
    opened = tool("nvim_open_file", "second", path=str(side))
    assert opened["opened"] and not opened["focused"]
    assert tool("nvim_current_buffer", "second")["bufnr"] == changed
    ambiguous = tool("nvim_get_buffer_content", "second", name="second.txt")
    assert ambiguous["reason"] == "ambiguous" and len(ambiguous["candidates"]) == 2
    assert tool("nvim_get_buffer_content", "second", name=str(side), match="exact")["lines"] == ["side"]
    assert tool("nvim_open_file", "second", path=str(side), focus=True)["focused"]
    edit("""luaeval("vim.diagnostic.set(vim.api.nvim_create_namespace('mcp-test'),0,{{lnum=0,col=0,message='fixture',severity=1}})")""")
    assert [d["message"] for d in tool("nvim_diagnostics", "second", severity="error")["diagnostics"]] == ["fixture"]
    assert tool("nvim_diagnostics", "first") == {"diagnostics": [], "total": 0}
    edit("""setqflist([{'bufnr': bufnr(), 'lnum': 1, 'text': 'quickfix'}])""")
    edit("""setloclist(0, [{'bufnr': bufnr(), 'lnum': 1, 'text': 'loclist'}])""")
    for kind in ("quickfix", "loclist"):
        assert tool("nvim_list_items", "second", list=kind)["items"][0]["text"] == kind
    wins = edit("winnr('$')")
    help_result = tool("help_query", "second", query="help", context=2, limit=1)
    match = help_result["matches"][0]
    assert match["tag"] == "help" and match["matchedBy"] == "exact" and match["found"] and match["context"]
    assert edit("winnr('$')") == wins and tool("nvim_current_buffer", "second")["bufnr"] == opened["bufnr"]
    tmux_id = run(["tmux", "display-message", "-p", "-t", "first", "#{session_id}"])
    for session in ("=first", tmux_id):
        assert [i["pid"] for i in tool("nvim_instances", session)["instances"] if i.get("current")] == [int(sessions["first"][0])]
    assert not any(i.get("current") for i in tool("nvim_instances", "fir")["instances"])
    for args in ({}, {"tmux_session": "fir"}, {"tmux_session": "missing-session"}, {"tmux_session": "first", "unknown": "x"}):
        failure = mcp("tools/call", {"name": "nvim_cwd", "arguments": args}, 5)[0]["result"]
        assert failure.get("isError") and "structuredContent" not in failure
    for name, args, code in (("nvim_buffers", {"limit": 0}, 400), ("unknown", {}, 404)):
        try:
            api(37125, "rpc", {"tool": name, "arguments": args}, {"X-Nvim-Pid": sessions["first"][0]})
            raise AssertionError("invalid RPC accepted")
        except HTTPError as e:
            assert e.code == code
    with HTTP.open(Request("http://127.0.0.1:37126/mcp", headers=headers, method="DELETE"), timeout=5) as res:
        assert res.status in (200, 204)
    try:
        mcp("tools/list", {}, 6)
        raise AssertionError("closed MCP session accepted")
    except HTTPError as e:
        assert e.code == 404


def run_test(tmp, stack):
    for port in (37125, 37126):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", port))  # Never talk to an existing service.

    bin_dir = tmp / "bin"
    bin_dir.mkdir()
    home = tmp / "test home"
    config = home / ".config"
    zdot = tmp / "zsh"
    zdot.mkdir()
    (config / "nvim").mkdir(parents=True)
    path = os.environ["PATH"]
    env = dict(HOME=str(home), PATH=f"{bin_dir}:{path}", XDG_RUNTIME_DIR=str(tmp),
               XDG_CONFIG_HOME=str(config), XDG_DATA_HOME=str(home / "data"),
               TMUX_TMPDIR=str(tmp), ZDOTDIR=str(zdot), TERM="xterm-256color",
               SHELL=shutil.which("zsh"))
    for key in ("GOCACHE", "GOMODCACHE"):
        env[key] = subprocess.check_output(["go", "env", key], text=True).strip()

    def run(args):
        result = subprocess.run(args, env=env, cwd=ROOT / "nvim", capture_output=True, text=True, timeout=60)
        assert result.returncode == 0, (args, result.stderr)
        return result.stdout.strip()

    def tmux(*args):
        return run(["tmux", "-f", "/dev/null", *args])

    def start(args):
        proc = subprocess.Popen(args, env=env, cwd=ROOT / "nvim")
        def stop():
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=5)
        stack.callback(stop)
        return proc

    def api(port, route, body=None, headers=None):
        data = json.dumps(body).encode() if body is not None else None
        req = Request(f"http://127.0.0.1:{port}/{route}", data, headers or {})
        with HTTP.open(req, timeout=5) as res:
            return json.load(res), res.headers

    deno = bin_dir / "deno"
    deno.write_text('#!/bin/sh\ntouch "$HOME/deno-called"\nexit 127\n')
    deno.chmod(0o755)

    # Capture manager calls in the disposable HOME. Launch the generated commands below.
    manager = "launchctl" if sys.platform == "darwin" else "systemctl"
    stub = bin_dir / manager
    stub.write_text('''#!/bin/sh
printf '%s\\n' "$*" >> "$HOME/manager-calls"
case "$1 $2" in
  "print "*) test -f "$HOME/manager-ready" && { printf '\\n state = running\\n pid = 123\\n'; exit 0; }
             echo "Could not find service" >&2; exit 113 ;;
  "--user show") printf 'ActiveState=active\\nSubState=running\\n' ;;
esac
''')
    stub.chmod(0o755)
    if manager == "launchctl":
        old_mcp = home / "Library/LaunchAgents/dev.kyoh86.nvim-mcp-proxy.plist"
    else:
        old_mcp = config / "systemd/user/nvim-mcp-proxy.service"
    old_mcp.parent.mkdir(parents=True, exist_ok=True)
    old_mcp.write_text("legacy Deno service")
    calls_file = home / "manager-calls"
    services = {}

    def launch_units():
        for name in ("nvim-proxy", "nvim-mcp-proxy"):
            if manager == "launchctl":
                with (home / "Library/LaunchAgents" / f"dev.kyoh86.{name}.plist").open("rb") as f:
                    services[name] = plistlib.load(f)["ProgramArguments"]
            else:
                unit = (config / "systemd/user" / f"{name}.service").read_text()
                services[name] = shlex.split(next(line.removeprefix("ExecStart=") for line in unit.splitlines()
                                                 if line.startswith("ExecStart=")))
        assert services["nvim-mcp-proxy"] == [services["nvim-proxy"][0], "-mcp"]
        return start(services["nvim-proxy"]), start(services["nvim-mcp-proxy"])

    def admin(cmd, activation=None):
        before = calls_file.stat().st_size if calls_file.exists() else 0
        args = ["nvim", "--headless", "-i", "NONE", "-u", "NONE", "--cmd", f"set rtp^={ROOT}/nvim",
                "--cmd", "let g:nvim_proxy_autostart=0", "-c", "runtime plugin/nvim-proxy.lua",
                "-c", f"lua local ok,err=pcall(vim.cmd.{cmd}); if not ok then io.stderr:write(tostring(err)); vim.cmd('cquit 1') end",
                "-c", "qa!"]
        with subprocess.Popen(args, env=env, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as proc:
            processes = None
            if activation:
                wait_for(lambda: proc.poll() is not None or
                         (calls_file.exists() and activation in calls_file.read_text()[before:]), timeout=60)
                if proc.poll() is None:
                    processes = launch_units()
            _, err = proc.communicate(timeout=60)
            assert proc.returncode == 0, (cmd, err)
            return processes

    restart = "restart nvim-proxy.service nvim-mcp-proxy.service"
    proxy, mcp_service = admin("NvimProxyInstall", ".nvim-mcp-proxy.plist" if manager == "launchctl" else restart)
    (home / "manager-ready").touch()
    executable = Path(services["nvim-proxy"][0])
    installed_inode = executable.stat().st_ino
    for proc in (proxy, mcp_service):
        proc.terminate()
        proc.wait(timeout=5)
    proxy, mcp_service = admin("NvimProxyUpdate", f"kickstart -k gui/{os.getuid()}/dev.kyoh86.nvim-mcp-proxy" if manager == "launchctl" else restart)
    assert executable.stat().st_ino != installed_inode

    (zdot / ".zshrc").write_text("\n".join("source " + shlex.quote(str(ROOT / "zsh/part" / f"{name}.zsh"))
                                         for name in ("nvim", "nvim_proxy", "zsh_history", "zsh_notify_done", "util/git_status_unsaved")))
    for folder in ("lua", "plugin"):
        (config / "nvim" / folder).symlink_to(ROOT / "nvim" / folder)
    (config / "nvim/init.lua").write_text("""
vim.env.GUISE_ADDRESS = 'guise-' .. vim.fn.getpid()
vim.env.EDITOR = 'editor-' .. vim.fn.getpid()
vim.env.VISUAL = vim.env.EDITOR
vim.env.PROXY_SESSION_SAMPLE = 'sample-' .. vim.fn.getpid()
""")
    for port in (37125, 37126):
        wait_for(lambda: api(port, "health")[0] == {"status": "ok"})
    stack.callback(lambda: subprocess.run(["tmux", "kill-server"], env=env, capture_output=True))

    sessions = {}
    shells = {}
    run(["git", "-C", str(tmp), "init", "--quiet"])
    run(["git", "-C", str(tmp), "config", "core.hooksPath", str(ROOT / "git/hooks")])
    run(["git", "-C", str(tmp), "config", "user.name", "Proxy test"])
    run(["git", "-C", str(tmp), "config", "user.email", "proxy@example.invalid"])
    for name in ("first", "second"):
        tmux("new-session", "-d", "-s", name, "-c", str(tmp))
    for name in ("first", "second"):
        pane = tmux("display", "-p", "-t", name, "#{pane_id}")
        wait_for(lambda: tmux("display", "-p", "-t", pane, "#{pane_current_command}") == "nvim")
        wait_for(lambda: "NVIM_SERVER_NAME=" in tmux("showenv", "-t", name))
        address = tmux("showenv", "-t", name, "NVIM_SERVER_NAME").split("=", 1)[1]
        pid = tmux("showenv", "-t", name, "NVIM_PID").split("=", 1)[1]
        assert run(["nvim", "--server", address, "--remote-expr", "getpid()"]) == pid
        assert tmux("showenv", "-t", name, "NVIM_PROXY_URL") == "NVIM_PROXY_URL=http://127.0.0.1:37125"
        assert "NVIM_PROXY_GO_PORT=" not in tmux("showenv", "-t", name)
        shell = tmux("split-window", "-dP", "-F", "#{pane_id}", "-t", pane, "-c", str(tmp))
        shells[name] = shell
        out = tmp / f"{name}.out"
        cmd = f'nvim_proxy_import_env PROXY_SESSION_SAMPLE && print -r -- "$PROXY_SESSION_SAMPLE:$REACT_EDITOR" > {shlex.quote(str(out))}'
        tmux("send-keys", "-t", shell, "-l", cmd)
        tmux("send-keys", "-t", shell, "Enter")
        wait_for(out.exists)
        assert out.read_text().strip() == f"sample-{pid}:editor-{pid}"
        sessions[name] = (pid, address)
    assert sessions["first"][0] != sessions["second"][0]

    # All routes belong to the selected editor, including after Go reconnects.
    def all_routes():
        records = api(37125, "routes")[0]
        return {str(r["pid"]) for r in records if r["routes"].get("/rpc") == "MessagePack-RPC" and r["routes"].get("/dirty-bufs") == "MessagePack-RPC"} == {
            pid for pid, _ in sessions.values()}
    try:
        wait_for(all_routes)
    except AssertionError:
        for name in sessions:
            print(tmux("capture-pane", "-p", "-t", name), file=sys.stderr)
        print(api(37125, "routes")[0], file=sys.stderr)
        raise
    proxy.terminate()
    proxy.wait(timeout=5)
    degraded = run(["nvim", "--server", sessions["first"][1], "--remote-expr", "execute('NvimProxyStatus')"])
    assert "WARNING: nvim-proxy http://127.0.0.1:37125" in degraded and "/routes:" in degraded, degraded
    assert "http://127.0.0.1:37126/health" in degraded, degraded
    # Ensure asks the manager to start installed services, then waits for /health.
    before = (home / "manager-calls").read_text()
    assert "--user start" not in before and "kickstart gui/" not in before, before
    run(["nvim", "--server", sessions["first"][1], "--remote-expr", "execute('NvimProxyEnsure')"])
    def requested_start():
        extra = (home / "manager-calls").read_text()[len(before):]
        return ("--user start" if manager == "systemctl" else "kickstart gui/") in extra
    wait_for(requested_start)
    proxy = start(services["nvim-proxy"])
    wait_for(all_routes)
    address = sessions["first"][1]
    summary = run(["nvim", "--server", address, "--remote-expr", "execute('NvimProxyStatus')"])
    assert "WARNING:" not in summary and "routes: 2" in summary, summary
    for _, (pid, _) in sessions.items():
        assert f"pid {pid} /rpc -> MessagePack-RPC" in summary, summary
    for port in (37125, 37126):
        assert f"http://127.0.0.1:{port}/health" in summary, summary
    run(["nvim", "--server", address, "--remote-expr", "execute('checkhealth nvim_proxy')"])
    def health_buffer():
        return run(["nvim", "--server", address, "--remote-expr", "join(getline(1,'$'), nr2char(10))"])
    wait_for(lambda: "routes: 2" in health_buffer())
    report = health_buffer()
    assert "37126/health" in report and "WARNING" not in report and "ERROR" not in report, report
    run(["nvim", "--server", address, "--remote-expr", "execute('bwipeout!')"])
    headers = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    def mcp(method, params, ident):
        return api(37126, "mcp", {"jsonrpc": "2.0", "method": method, "params": params, "id": ident}, headers)

    handshake, reply_headers = mcp("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                                                 "clientInfo": {"name": "session-test", "version": "1"}}, 1)
    assert handshake["result"]["protocolVersion"] == "2025-03-26"
    headers["Mcp-Session-Id"] = reply_headers["Mcp-Session-Id"]
    initialized = Request("http://127.0.0.1:37126/mcp", json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}).encode(), headers)
    with HTTP.open(initialized, timeout=5) as res:
        assert res.status == 202
    for name, (pid, address) in sessions.items():
        run(["nvim", "--server", address, "--remote-expr", f"execute('edit {name}.txt | call setline(1, \"changed\")')"])
        status, _ = api(37125, "dirty-bufs", {"mode": "status", "dir": str(tmp)}, {"X-Nvim-Pid": pid})
        assert status["files"] == [f"{name}.txt"], status
        shell = shells[name]
        tmux("send-keys", "-t", shell, "git status --short -uno", "Enter")
        wait_for(lambda: "Unsaved buffers (cwd): 1" in tmux("capture-pane", "-p", "-t", shell))
        assert f"{name}.txt" in tmux("capture-pane", "-p", "-t", shell)
        reply, _ = mcp("tools/call", {"name": "nvim_current_buffer", "arguments": {"tmux_session": name}}, 2)
        buf = reply["result"]["structuredContent"]
        assert Path(buf["name"]).name == f"{name}.txt", buf

    # The target PID must be resolved again on the next call on the same connection.
    tmux("set-env", "-t", "first", "NVIM_PID", "2147483647")
    try:
        failed, _ = mcp("tools/call", {"name": "nvim_cwd", "arguments": {"tmux_session": "first"}}, 3)
        assert failed["result"].get("isError") and "Unknown Neovim PID" in failed["result"]["content"][0]["text"]
    finally:
        tmux("set-env", "-t", "first", "NVIM_PID", sessions["first"][0])
    verify_mcp_tools(mcp, api, headers, sessions, tmp, run)

    # Exercise Git's actual hook (its stdin is /dev/null even in tmux).
    pid, address = sessions["first"]
    assert run(["nvim", "--server", address, "--remote-expr", 'exists("*denops#request")']) == "0"
    editor = tmux("display", "-p", "-t", "first:.0", "#{pane_id}")
    other = tmux("display", "-p", "-t", "second:.0", "#{pane_id}")

    @contextmanager
    def pending_confirmation():
        caller = HTTPConnection("127.0.0.1", 37125, timeout=3)
        try:
            caller.request("POST", "/dirty-bufs", json.dumps({"dir": str(tmp)}), {"X-Nvim-Pid": pid})
            wait_for(lambda: "Commit anyway?" in tmux("capture-pane", "-p", "-t", editor))
            yield caller
        finally:
            caller.close()

    # Record this operation's real ID so we can deliver a late yes during
    # the next one. Neither client owns the editor connection.
    observe = """local m = require('kyoh86.lib.dirty_bufs'); local confirm = m.confirm
        m.confirm = function(dir, chan, id, ms)
          m.confirm = confirm
          vim.g.test_cancelled_choice = {chan, id}
          return confirm(dir, chan, id, ms)
        end"""
    run(["nvim", "--server", address, "--remote-expr", "execute(" + json.dumps("lua " + " ".join(observe.splitlines())) + ")"])
    with pending_confirmation():
        with HTTP.open(Request("http://127.0.0.1:37125/dirty-bufs", json.dumps({"dir": str(tmp)}).encode(),
                               {"X-Nvim-Pid": pid}), timeout=3) as concurrent:
            assert concurrent.read() == b"skip"
    wait_for(lambda: "Commit anyway?" not in tmux("capture-pane", "-p", "-t", editor), timeout=3)

    def commit(attempt, key=None, clean=False):
        result = tmp / f"commit-{attempt}.result"
        cmd = f"git commit --allow-empty -m {attempt}; print $? > {shlex.quote(str(result))}"
        tmux("send-keys", "-t", shells["first"], "-l", cmd)
        tmux("send-keys", "-t", shells["first"], "Enter")
        if not clean:
            prompt = "Commit anyway?"
            wait_for(lambda: prompt in tmux("capture-pane", "-p", "-t", editor))
            assert "first.txt" in tmux("capture-pane", "-p", "-t", editor)
            assert prompt not in tmux("capture-pane", "-p", "-t", other)
            if attempt == "decline":
                # Use a request for acknowledgement that Go processed the stale
                # ID before sending the real answer. Lua normally notifies.
                run(["nvim", "--server", address, "--remote-expr",
                     "rpcrequest(g:test_cancelled_choice[0], 'dirty_bufs_choice', g:test_cancelled_choice[1], v:true)"])
            if key:
                if key == "y":
                    time.sleep(1.6)  # A human choice can outlast the ordinary RPC deadline.
                    status, _ = api(37125, "dirty-bufs", {"mode": "status", "dir": str(tmp)}, {"X-Nvim-Pid": pid})
                    assert status["files"] == ["first.txt"], status
                tmux("send-keys", "-t", editor, key)
        wait_for(result.exists)
        wait_for(lambda: "Commit anyway?" not in tmux("capture-pane", "-p", "-t", editor))
        return result.read_text().strip()

    tmux("send-keys", "-t", editor, "i")
    wait_for(lambda: run(["nvim", "--server", address, "--remote-expr", "mode()"]) == "i")
    assert commit("decline", "n") != "0"
    assert commit("expire") != "0"
    assert "unsaved buffers were not approved" in tmux("capture-pane", "-p", "-t", shells["first"])
    assert commit("accept", "y") == "0"
    run(["nvim", "--server", sessions["first"][1], "--remote-expr", "execute('write')"])
    assert commit("clean", clean=True) == "0"
    assert run(["git", "-C", str(tmp), "log", "--format=%s"]) == "clean\naccept"

    run(["nvim", "--server", address, "--remote-expr", "setline(1, 'disconnect while pending')"])
    with pending_confirmation() as caller:
        run(["nvim", "--server", address, "--remote-expr", "chanclose(g:test_cancelled_choice[0])"])
        assert caller.getresponse().status == 502
    wait_for(all_routes)
    wait_for(lambda: "Commit anyway?" not in tmux("capture-pane", "-p", "-t", editor))
    run(["nvim", "--server", address, "--remote-send", "<Cmd>qa!<CR>"])
    wait_for(lambda: "NVIM_PID=" not in tmux("showenv", "-t", "first"))
    assert "NVIM_SERVER_NAME=" not in tmux("showenv", "-t", "first")
    remaining = sessions["second"][0]
    wait_for(lambda: [str(r["pid"]) for r in api(37125, "routes")[0]] == [remaining])
    assert tmux("showenv", "-t", "second", "NVIM_PID") == f"NVIM_PID={remaining}"
    for proc in (mcp_service, proxy):
        proc.terminate()
        proc.wait(timeout=5)
    admin("NvimProxyUninstall")
    assert not executable.exists() and not old_mcp.exists()
    assert not (home / "deno-called").exists()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp, ExitStack() as stack:
        run_test(Path(tmp), stack)
    print("PASS: service lifecycle and healthcheck, two tmux sessions, zsh, Git and all 12 MCP tools without Denops")
