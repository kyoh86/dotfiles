"""Exercise :NvimProxyInstall and the default ports in two editors with independent terminal shells."""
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
import threading
import termios
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import build_opener, ProxyHandler, Request

ROOT = Path(__file__).resolve().parents[2]
PROFILE = os.environ.get("TEST_NVIM_APPNAME", "nvim")
assert PROFILE in ("nvim", "nvterm")
PROXY_PORT, MCP_PORT = (37225, 37226) if PROFILE == "nvterm" else (37125, 37126)
PROXY_NAME, MCP_NAME = f"{PROFILE}-proxy", f"{PROFILE}-mcp-proxy"
PROXY_URL, MCP_URL = (f"http://127.0.0.1:{p}" for p in (PROXY_PORT, MCP_PORT))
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
        reply, _ = mcp("tools/call", {"name": tool_name, "arguments": options}, 3, sessions[session][0])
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
    # Outside an editor the registry is visible, but no editor is selected implicitly.
    listing = mcp("tools/call", {"name": "nvim_instances", "arguments": {}}, 5)[0]["result"]
    assert not any(i.get("current") for i in listing["structuredContent"]["instances"])
    for pid in (None, "invalid", "2147483647"):
        failure = mcp("tools/call", {"name": "nvim_cwd", "arguments": {}}, 5, pid)[0]["result"]
        assert failure.get("isError") and "structuredContent" not in failure
    for name, args, code in (("nvim_buffers", {"limit": 0}, 400), ("unknown", {}, 404)):
        try:
            api(PROXY_PORT, "rpc", {"tool": name, "arguments": args}, {"X-Nvim-Pid": sessions["first"][0]})
            raise AssertionError("invalid RPC accepted")
        except HTTPError as e:
            assert e.code == code
    with HTTP.open(Request(MCP_URL + "/mcp", headers=headers, method="DELETE"), timeout=5) as res:
        assert res.status in (200, 204)
    try:
        mcp("tools/list", {}, 6)
        raise AssertionError("closed MCP session accepted")
    except HTTPError as e:
        assert e.code == 404


def run_test(tmp, stack):
    for port in (PROXY_PORT, MCP_PORT):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", port))  # Never talk to an existing service.

    bin_dir = tmp / "bin"
    bin_dir.mkdir()
    home = tmp / "test home"
    config = home / ".config"
    zdot = tmp / "zsh"
    zdot.mkdir()
    (config / PROFILE).mkdir(parents=True)
    path = os.environ["PATH"]
    env = dict(NVIM_APPNAME=PROFILE, HOME=str(home), PATH=f"{bin_dir}:{path}", XDG_RUNTIME_DIR=str(tmp),
               XDG_CONFIG_HOME=str(config), XDG_DATA_HOME=str(home / "data"),
               ZDOTDIR=str(zdot), TERM="xterm-256color",
               SHELL=shutil.which("zsh"))
    for key in ("GOCACHE", "GOMODCACHE"):
        env[key] = subprocess.check_output(["go", "env", key], text=True).strip()

    def run(args):
        result = subprocess.run(args, env=env, cwd=ROOT / "nvim", capture_output=True, text=True, timeout=60)
        assert result.returncode == 0, (args, result.stderr)
        return result.stdout.strip()

    def start(args, tty=None):
        proc = subprocess.Popen(args, env=env, cwd=tmp, stdin=tty or subprocess.DEVNULL,
                                stdout=tty, stderr=tty)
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
        old_mcp = home / f"Library/LaunchAgents/dev.kyoh86.{MCP_NAME}.plist"
    else:
        old_mcp = config / f"systemd/user/{MCP_NAME}.service"
    old_mcp.parent.mkdir(parents=True, exist_ok=True)
    old_mcp.write_text("legacy Deno service")
    calls_file = home / "manager-calls"
    services = {}

    def launch_units():
        for name in (PROXY_NAME, MCP_NAME):
            if manager == "launchctl":
                with (home / "Library/LaunchAgents" / f"dev.kyoh86.{name}.plist").open("rb") as f:
                    services[name] = plistlib.load(f)["ProgramArguments"]
            else:
                unit = (config / "systemd/user" / f"{name}.service").read_text()
                services[name] = shlex.split(next(line.removeprefix("ExecStart=") for line in unit.splitlines()
                                                 if line.startswith("ExecStart=")))
        assert services[MCP_NAME][0] == services[PROXY_NAME][0] and "-mcp" in services[MCP_NAME]
        return start(services[PROXY_NAME]), start(services[MCP_NAME])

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

    restart = f"restart {PROXY_NAME}.service {MCP_NAME}.service"
    proxy, mcp_service = admin("NvimProxyInstall", f".{MCP_NAME}.plist" if manager == "launchctl" else restart)
    (home / "manager-ready").touch()
    executable = Path(services[PROXY_NAME][0])
    installed_inode = executable.stat().st_ino
    for proc in (proxy, mcp_service):
        proc.terminate()
        proc.wait(timeout=5)
    proxy, mcp_service = admin("NvimProxyUpdate", f"kickstart -k gui/{os.getuid()}/dev.kyoh86.{MCP_NAME}" if manager == "launchctl" else restart)
    assert executable.stat().st_ino != installed_inode

    (zdot / ".zshrc").write_text("\n".join("source " + shlex.quote(str(ROOT / "zsh/part" / f"{name}.zsh"))
                                         for name in ("nvim_proxy", "zsh_history", "zsh_notify_done", "util/git_status_unsaved")))
    for folder in ("lua", "plugin"):
        (config / PROFILE / folder).symlink_to(ROOT / "nvim" / folder)
    (config / PROFILE / "init.lua").write_text("""
vim.env.GUISE_ADDRESS = 'guise-' .. vim.fn.getpid()
vim.env.EDITOR = 'editor-' .. vim.fn.getpid()
vim.env.VISUAL = vim.env.EDITOR
vim.env.PROXY_SESSION_SAMPLE = 'sample-' .. vim.fn.getpid()
""")
    for port in (PROXY_PORT, MCP_PORT):
        wait_for(lambda: api(port, "health")[0] == {"status": "ok"})
    sessions = {}
    shells = {}
    run(["git", "-C", str(tmp), "init", "--quiet"])
    run(["git", "-C", str(tmp), "config", "core.hooksPath", str(ROOT / "git/hooks")])
    run(["git", "-C", str(tmp), "config", "user.name", "Proxy test"])
    run(["git", "-C", str(tmp), "config", "user.email", "proxy@example.invalid"])
    def expr(address, code):
        return run(["nvim", "--server", address, "--remote-expr", code])

    def send_shell(name, command):
        _, address = sessions[name]
        expr(address, f"chansend({shells[name]}, {json.dumps(command)} .. nr2char(13))")

    def editor_text(address):
        return expr(address, """join(getline(1, '$'), nr2char(10))""")

    def terminal_text(name):
        _, address = sessions[name]
        return expr(address, """join(getbufline(g:test_shell_buf, 1, '$'), nr2char(10))""")

    for name in ("first", "second"):
        address = str(tmp / f"{name}.sock")
        reader, writer = os.openpty()
        termios.tcsetwinsize(writer, (40, 140))
        def drain(fd):
            with os.fdopen(fd, "rb", buffering=0) as stream:
                try:
                    while stream.read(65536):
                        pass
                except OSError:  # The editor closed its PTY.
                    pass
        threading.Thread(target=drain, args=(reader,), daemon=True).start()
        try:
            start(["nvim", "-i", "NONE", "--listen", address], tty=writer)
        finally:
            os.close(writer)
        wait_for(lambda: Path(address).is_socket())
        wait_for(lambda: expr(address, "len(nvim_list_uis())") == "1")
        pid = expr(address, "getpid()")
        assert expr(address, "$NVIM_PID") == pid
        assert expr(address, "$NVIM_SERVER_NAME") == address
        assert expr(address, "$NVIM_PROXY_URL") == PROXY_URL
        assert expr(address, "$NVIM_MCP_PROXY_URL") == MCP_URL + "/mcp"
        sessions[name] = (pid, address)
        expr(address, "execute('new | terminal zsh -i')")
        shells[name] = int(expr(address, "&channel"))
        expr(address, "execute('let g:test_shell_buf = bufnr() | wincmd p')")
        out = tmp / f"{name}.out"
        wait_for(lambda: any(str(r["pid"]) == pid for r in api(PROXY_PORT, "routes")[0]))
        cmd = f'nvim_proxy_import_env PROXY_SESSION_SAMPLE && print -r -- "$PROXY_SESSION_SAMPLE:$REACT_EDITOR:$NVIM_PID" > {shlex.quote(str(out))}'
        send_shell(name, cmd)
        wait_for(out.exists)
        assert out.read_text().strip() == f"sample-{pid}:editor-{pid}:{pid}"
    assert sessions["first"][0] != sessions["second"][0]

    # All routes belong to the selected editor, including after Go reconnects.
    def all_routes():
        records = api(PROXY_PORT, "routes")[0]
        return {str(r["pid"]) for r in records if r["routes"].get("/rpc") == "MessagePack-RPC" and r["routes"].get("/dirty-bufs") == "MessagePack-RPC"} == {
            pid for pid, _ in sessions.values()}
    wait_for(all_routes)
    proxy.terminate()
    proxy.wait(timeout=5)
    degraded = run(["nvim", "--server", sessions["first"][1], "--remote-expr", "execute('NvimProxyStatus')"])
    assert f"WARNING: {PROXY_NAME} {PROXY_URL}" in degraded and "/routes:" in degraded, degraded
    assert MCP_URL + "/health" in degraded, degraded
    # Ensure asks the manager to start installed services, then waits for /health.
    before = (home / "manager-calls").read_text()
    assert "--user start" not in before and "kickstart gui/" not in before, before
    run(["nvim", "--server", sessions["first"][1], "--remote-expr", "execute('NvimProxyEnsure')"])
    def requested_start():
        extra = (home / "manager-calls").read_text()[len(before):]
        return ("--user start" if manager == "systemctl" else "kickstart gui/") in extra
    wait_for(requested_start)
    proxy = start(services[PROXY_NAME])
    wait_for(all_routes)
    address = sessions["first"][1]
    summary = run(["nvim", "--server", address, "--remote-expr", "execute('NvimProxyStatus')"])
    assert "WARNING:" not in summary and "routes: 2" in summary, summary
    for _, (pid, _) in sessions.items():
        assert f"pid {pid} /rpc -> MessagePack-RPC" in summary, summary
    for port in (PROXY_PORT, MCP_PORT):
        assert f"http://127.0.0.1:{port}/health" in summary, summary
    run(["nvim", "--server", address, "--remote-expr", "execute('checkhealth nvim_proxy')"])
    def health_buffer():
        return run(["nvim", "--server", address, "--remote-expr", "join(getline(1,'$'), nr2char(10))"])
    wait_for(lambda: "routes: 2" in health_buffer())
    report = health_buffer()
    assert MCP_URL + "/health" in report and "WARNING" not in report and "ERROR" not in report, report
    run(["nvim", "--server", address, "--remote-expr", "execute('bwipeout!')"])
    headers = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    def mcp(method, params, ident, pid=None):
        return api(MCP_PORT, "mcp", {"jsonrpc": "2.0", "method": method, "params": params, "id": ident},
                   {**headers, **({"X-Nvim-Pid": pid} if pid is not None else {})})

    handshake, reply_headers = mcp("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                                                 "clientInfo": {"name": "session-test", "version": "1"}}, 1)
    assert handshake["result"]["protocolVersion"] == "2025-03-26"
    headers["Mcp-Session-Id"] = reply_headers["Mcp-Session-Id"]
    initialized = Request(MCP_URL + "/mcp", json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}).encode(), headers)
    with HTTP.open(initialized, timeout=5) as res:
        assert res.status == 202
    for name, (pid, address) in sessions.items():
        run(["nvim", "--server", address, "--remote-expr", f"execute('edit {name}.txt | call setline(1, \"changed\")')"])
        status, _ = api(PROXY_PORT, "dirty-bufs", {"mode": "status", "dir": str(tmp)}, {"X-Nvim-Pid": pid})
        assert status["files"] == [f"{name}.txt"], status
        send_shell(name, "git status --short -uno")
        wait_for(lambda: "Unsaved buffers (cwd): 1" in terminal_text(name))
        assert f"{name}.txt" in terminal_text(name)
        reply, _ = mcp("tools/call", {"name": "nvim_current_buffer", "arguments": {}}, 2, pid)
        buf = reply["result"]["structuredContent"]
        assert Path(buf["name"]).name == f"{name}.txt", buf

    verify_mcp_tools(mcp, api, headers, sessions, tmp, run)

    # Exercise Git's actual hook from a real terminal.
    pid, address = sessions["first"]
    assert run(["nvim", "--server", address, "--remote-expr", 'exists("*denops#request")']) == "0"
    other = sessions["second"][1]

    @contextmanager
    def pending_confirmation():
        caller = HTTPConnection("127.0.0.1", PROXY_PORT, timeout=3)
        try:
            caller.request("POST", "/dirty-bufs", json.dumps({"dir": str(tmp)}), {"X-Nvim-Pid": pid})
            wait_for(lambda: "Commit anyway?" in editor_text(address))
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
        with HTTP.open(Request(PROXY_URL + "/dirty-bufs", json.dumps({"dir": str(tmp)}).encode(),
                               {"X-Nvim-Pid": pid}), timeout=3) as concurrent:
            assert concurrent.read() == b"skip"
    wait_for(lambda: "Commit anyway?" not in editor_text(address), timeout=3)

    def commit(attempt, key=None, clean=False):
        result = tmp / f"commit-{attempt}.result"
        cmd = f"git commit --allow-empty -m {attempt}; print $? > {shlex.quote(str(result))}"
        send_shell("first", cmd)
        if not clean:
            prompt = "Commit anyway?"
            wait_for(lambda: prompt in editor_text(address))
            assert "first.txt" in editor_text(address)
            assert prompt not in editor_text(other)
            if attempt == "decline":
                # Use a request for acknowledgement that Go processed the stale
                # ID before sending the real answer. Lua normally notifies.
                run(["nvim", "--server", address, "--remote-expr",
                     "rpcrequest(g:test_cancelled_choice[0], 'dirty_bufs_choice', g:test_cancelled_choice[1], v:true)"])
            if key:
                if key == "y":
                    time.sleep(1.6)  # A human choice can outlast the ordinary RPC deadline.
                    status, _ = api(PROXY_PORT, "dirty-bufs", {"mode": "status", "dir": str(tmp)}, {"X-Nvim-Pid": pid})
                    assert status["files"] == ["first.txt"], status
                run(["nvim", "--server", address, "--remote-send", key])
        wait_for(result.exists)
        wait_for(lambda: "Commit anyway?" not in editor_text(address))
        return result.read_text().strip()

    run(["nvim", "--server", address, "--remote-send", "i"])
    wait_for(lambda: run(["nvim", "--server", address, "--remote-expr", "mode()"]) == "i")
    assert commit("decline", "n") != "0"
    assert commit("expire") != "0"
    assert "unsaved buffers were not approved" in terminal_text("first")
    assert commit("accept", "y") == "0"
    run(["nvim", "--server", sessions["first"][1], "--remote-expr", "execute('write')"])
    assert commit("clean", clean=True) == "0"
    assert run(["git", "-C", str(tmp), "log", "--format=%s"]) == "clean\naccept"

    run(["nvim", "--server", address, "--remote-expr", "setline(1, 'disconnect while pending')"])
    with pending_confirmation() as caller:
        run(["nvim", "--server", address, "--remote-expr", "chanclose(g:test_cancelled_choice[0])"])
        assert caller.getresponse().status == 502
    wait_for(all_routes)
    wait_for(lambda: "Commit anyway?" not in editor_text(address))
    run(["nvim", "--server", address, "--remote-send", "<Cmd>qa!<CR>"])
    remaining = sessions["second"][0]
    wait_for(lambda: [str(r["pid"]) for r in api(PROXY_PORT, "routes")[0]] == [remaining])
    assert expr(sessions["second"][1], "$NVIM_PID") == remaining
    for proc in (mcp_service, proxy):
        proc.terminate()
        proc.wait(timeout=5)
    admin("NvimProxyUninstall")
    assert not executable.exists() and not old_mcp.exists()
    assert not (home / "deno-called").exists()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp, ExitStack() as stack:
        run_test(Path(tmp), stack)
    print("PASS: service lifecycle and healthcheck, two Neovim terminals, zsh, Git and all 12 MCP tools without Denops")
