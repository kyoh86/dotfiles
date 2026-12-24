"""Exercise :Git commands and Git's editor wait in Neovim's built-in terminal."""
import os
from pathlib import Path
import json
import subprocess
import tempfile
import time


NVIM_CONFIG = Path(__file__).resolve().parents[1]
DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
GUISE = Path(os.environ.get("NVIM_GUISE_PATH") or DATA / "nvim/lazy/vim-guise")


def wait_for(check, message):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if check():
            return
        time.sleep(0.05)
    raise AssertionError(message)


def check(tmp):
    assert (GUISE / "plugin/guise.vim").is_file(), "set NVIM_GUISE_PATH to a vim-guise checkout"
    repo = tmp / "work tree"
    repo.mkdir()
    addr = str(tmp / "nvim.sock")
    env = dict(HOME=str(tmp), PATH=os.environ["PATH"], SHELL="/bin/sh", TERM="xterm-256color",
               XDG_RUNTIME_DIR=str(tmp), GIT_CONFIG_NOSYSTEM="1", GUISE_ADDRESS="unix:" + str(tmp / "stale.sock"),
               TEST_CONFIG=str(NVIM_CONFIG), TEST_GUISE=str(GUISE))

    def run(*args):
        return subprocess.check_output(args, env=env, cwd=repo, text=True, timeout=6).strip()

    def expr(code):
        return run("nvim", "--headless", "--server", addr, "--remote-expr", code)

    init = tmp / "init.lua"
    init.write_text("""
vim.g["guise#enable_headless"] = 1
vim.opt.rtp:prepend(vim.env.TEST_CONFIG)
vim.opt.rtp:prepend(vim.env.TEST_GUISE)
vim.cmd.runtime("lua/kyoh86/conf/quitable.lua")
vim.cmd.runtime("lua/kyoh86/conf/terminal.lua")
local guise = require("kyoh86.plug.guise")
guise.init()
vim.cmd.runtime("plugin/guise.vim")
guise.config()
""")
    run("git", "init", "-q")
    run("git", "config", "user.name", "Guise test")
    run("git", "config", "user.email", "guise@example.invalid")
    parent = subprocess.Popen(["nvim", "--headless", "-u", str(init), "-i", "NONE", "--listen", addr],
                              cwd=repo, env=env, stdin=subprocess.DEVNULL)
    try:
        wait_for(lambda: Path(addr).exists() and expr("!empty($GUISE_ADDRESS)") == "1", "guise did not start")

        def layout():
            return expr("string(map(gettabinfo(), {_, t -> winlayout(t.tabnr)}))")

        # Invoke from a window-local cwd while the editor's global cwd is outside Git.
        expr("execute('cd .. | lcd work\\ tree')")
        expr("execute('lua vim.notify = function(msg, level) vim.g.test_notice = {msg, level} end')")
        initial = layout()
        hook = repo / ".git/hooks/pre-commit"
        hook.write_text('#!/bin/sh\ntest -t 2 || { echo "missing tty" >&2; exit 1; }\n'
                        'test ! -f .git/decline || { echo "declined by hook" >&2; exit 1; }\n')
        hook.chmod(0o755)
        (repo / "direct").write_text("staged\n")
        run("git", "add", "direct")
        decline = repo / ".git/decline"
        decline.touch()
        run("nvim", "--server", addr, "--remote-send", r"\gcc")
        wait_for(lambda: expr("get(g:, 'test_notice', []) ==# ['declined by hook', luaeval('vim.log.levels.ERROR')]") == "1",
                 "GitCommit did not report the hook's rejection")
        assert layout() == initial and run("git", "diff", "--cached", "--name-only") == "direct"
        decline.unlink()

        for action in ("Cancel", "Apply"):
            command = "GitCommit" if action == "Cancel" else "Git c"
            expr(f"execute('unlet! g:test_notice | {command}')")
            wait_for(lambda: expr("exists(':Apply')") == "2", "GitCommit did not reach Guise")
            expr('setline(1, "from GitCommit")')
            expr(f"execute('{action}')")
            wait_for(lambda: expr("exists('g:test_notice')") == "1", "GitCommit did not report its result")
            level = "INFO" if action == "Apply" else "ERROR"
            assert expr(f"g:test_notice[1] == luaeval('vim.log.levels.{level}')") == "1"
            assert layout() == initial
            assert expr("""empty(filter(getbufinfo(), {_, b -> getbufvar(b.bufnr, '&buftype') ==# 'terminal'}))""") == "1"
            if action == "Cancel":
                assert run("git", "diff", "--cached", "--name-only") == "direct"
        assert run("git", "log", "--format=%s") == "from GitCommit"

        target = run("git", "rev-parse", "HEAD")
        (repo / "fixup").write_text("change\n")
        run("git", "add", "fixup")
        choose_fixup = (
            "lua require('kyoh86.lib.pick').cli = function(_, _, _, opts) "
            "for _, action in ipairs(opts.actions) do if action.key == '<C-f>' then "
            "action.run({{hash='%s'}}) end end end" % target
        )
        expr("execute(" + json.dumps(choose_fixup) + ")")
        for reject in (True, False):
            if reject:
                decline.touch()
            else:
                decline.unlink()
            expr("""execute("unlet! g:test_notice | lua require('kyoh86.lib.pick.git').log()")""")
            wait_for(lambda: expr("exists('g:test_notice')") == "1", "fixup did not finish")
            assert (run("git", "rev-parse", "HEAD") == target) == reject
        assert run("git", "log", "-1", "--format=%s") == "fixup! from GitCommit"

        def git_command(subcommand, level):
            expr(f"execute('unlet! g:test_notice | Git {subcommand}')")
            wait_for(lambda: expr("exists('g:test_notice')") == "1", f"Git {subcommand} did not finish")
            message = expr("g:test_notice[0]")
            assert expr(f"g:test_notice[1] == luaeval('vim.log.levels.{level}')") == "1", message
            assert layout() == initial
            return message

        assert expr("getcompletion('Git ', 'cmdline') ==# ['commit', 'pull', 'push']") == "1"
        git_command("pu", "WARN")
        git_command("pull", "ERROR")  # No upstream yet.
        branch = run("git", "branch", "--show-current")
        remote = str(tmp / "bare remote")
        run("git", "init", "--bare", "-q", "-b", branch, remote)
        run("git", "remote", "add", "origin", remote)
        run("git", "config", f"branch.{branch}.remote", "origin")
        run("git", "config", f"branch.{branch}.merge", f"refs/heads/{branch}")
        git_command("pus", "INFO")
        assert run("git", "-C", remote, "rev-parse", "HEAD") == run("git", "rev-parse", "HEAD")

        peer = tmp / "peer"
        run("git", "clone", "-q", remote, str(peer))
        (peer / "direct").write_text("from upstream\n")
        run("git", "-C", str(peer), "-c", "user.name=Peer", "-c", "user.email=peer@example.invalid",
            "commit", "-qam", "upstream change")
        run("git", "-C", str(peer), "push", "-q")
        upstream = run("git", "-C", remote, "rev-parse", "HEAD")
        assert "rejected" in git_command("push", "ERROR")
        expr("execute('set autoread | edit direct')")
        git_command("pul", "INFO")
        assert run("git", "rev-parse", "HEAD") == upstream
        assert expr("getline(1)") == "from upstream"

        expr("execute('cd ' .. fnameescape(getcwd()))")
        expr("execute('terminal')")
        channel = int(expr("&channel"))

        def edit(cmd):
            status.unlink(missing_ok=True)
            shell = cmd + '; echo $? > "$HOME/git-status"'
            expr(f"chansend({channel}, {json.dumps(shell)} .. nr2char(13))")
            wait_for(lambda: expr("exists(':Apply') == 2 && &filetype ==# 'gitcommit' && &bufhidden ==# 'wipe'") == "1",
                     "Git did not reach the commit editor")

        def finish(action, success):
            if action.startswith(":"):
                expr(f"execute('{action[1:]}')")
            else:
                run("nvim", "--server", addr, "--remote-send", action)
            wait_for(status.exists, "Git did not finish after " + action)
            assert (status.read_text().strip() == "0") == success, action
            assert not list((repo / ".git").glob(".nvim-commit.*"))

        status = tmp / "git-status"
        original = expr("win_getid()")
        initial = layout()
        run("nvim", "--server", addr, "--remote-send", "i")
        wait_for(lambda: expr("mode()") == "t", "terminal did not enter input mode")
        edit("git commit --allow-empty")
        expr('setline(1, "from built-in terminal")')
        finish(":wq", True)
        assert expr("win_getid()") == original and expr("&buftype") == "terminal"
        assert layout() == initial
        wait_for(lambda: expr("mode()") == "t", "returning from :wq lost terminal input")

        expr("execute('tabnew notes.txt | vsplit other.txt')")
        expr('setline(1, "unsaved")')
        original = expr("win_getid()")
        initial = layout()
        edit("git commit --allow-empty")
        expr('setline(1, "keep my work")')
        finish(r"\a", True)
        assert run("git", "log", "-1", "--format=%s") == "keep my work"
        assert expr("win_getid()") == original and layout() == initial
        assert expr("&modified && getline(1) ==# 'unsaved'") == "1"

        (repo / "staged").write_text("keep staged\n")
        run("git", "add", "staged")
        head = run("git", "rev-parse", "HEAD")
        index = run("git", "write-tree")
        edit("git commit --amend --allow-empty-message")
        expr('setline(1, "discard even after saving")')
        expr("execute('write')")
        finish(r"\c", False)
        assert run("git", "rev-parse", "HEAD") == head and run("git", "write-tree") == index
        assert expr("win_getid()") == original and layout() == initial
        assert expr("&modified && getline(1) ==# 'unsaved'") == "1"

        expr("execute('write | edit .git/COMMIT_EDITMSG')")
        assert expr("exists(':Cancel')") == "0"
        edit("git commit")
        expr('setline(1, "preserve open message window")')
        finish(":Apply", True)
        assert run("git", "log", "-1", "--format=%s") == "preserve open message window"
        assert expr("win_getid()") == original and layout() == initial
        assert expr("expand('%:t') ==# 'COMMIT_EDITMSG' && !exists(':Apply')") == "1"

        # A regular file with the same basename still goes through the normal editor.
        shell = 'mkdir other && touch other/COMMIT_EDITMSG && $EDITOR other/COMMIT_EDITMSG && touch "$HOME/edited"'
        expr(f"chansend({channel}, {json.dumps(shell)} .. nr2char(13))")
        wait_for(lambda: expr("expand('%:p:h:t') ==# 'other' && &bufhidden ==# 'wipe'") == "1",
                 "regular editor request did not open")
        assert expr("exists(':Cancel')") == "0"
        expr("execute('wq')")
        wait_for((tmp / "edited").exists, "regular editor request did not finish")
    finally:
        parent.terminate()
        parent.wait(timeout=5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        check(Path(tmp))
    print("PASS: :Git commit, pull and push, completion, hook rejection and editor layout")
