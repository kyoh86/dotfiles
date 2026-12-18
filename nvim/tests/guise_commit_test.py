"""Exercise Git's editor wait in Neovim's built-in terminal."""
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
               XDG_RUNTIME_DIR=str(tmp), GIT_CONFIG_NOSYSTEM="1",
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
        expr("execute('terminal')")
        channel = int(expr("&channel"))

        def layout():
            return expr("string(map(gettabinfo(), {_, t -> winlayout(t.tabnr)}))")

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
    print("PASS: commit apply, cancel and :wq preserve the editor layout and return Git's result")
