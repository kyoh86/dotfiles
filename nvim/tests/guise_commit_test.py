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
for _, spec in ipairs(require("kyoh86.plug.others")) do
  if spec[1] == "lambdalisue/vim-guise" then
    spec.init()
    spec.config()
  end
end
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

        def commit(message):
            done = tmp / "committed"
            command = 'git commit --allow-empty && touch "$HOME/committed"'
            expr(f"chansend({channel}, {json.dumps(command)} .. nr2char(13))")
            wait_for(lambda: expr("expand('%:t') ==# 'COMMIT_EDITMSG' && &bufhidden ==# 'wipe'") == "1",
                     "Git did not reach the parent's editor")
            expr(f"setline(1, {json.dumps(message)})")
            expr("execute('wq')")
            wait_for(done.exists, "Git did not finish after :wq")
            assert run("git", "log", "-1", "--format=%s") == message
            done.unlink()

        original = expr("win_getid()")
        commit("from built-in terminal")
        assert expr("win_getid()") == original and expr("&buftype") == "terminal"
        expr("execute('edit notes.txt | call setline(1, \"unsaved\")')")
        commit("keep my work")
        assert expr("win_getid()") == original
        assert expr("expand('%:t') ==# 'notes.txt' && &modified && getline(1) ==# 'unsaved'") == "1"
        assert expr("tabpagenr('$') == 1 && winnr('$') == 1") == "1"

        expr("execute('write | edit .git/COMMIT_EDITMSG')")
        commit("reuse open message")
        assert expr("tabpagenr('$') == 1 && winnr('$') == 1 && bufname() ==# ''") == "1"
    finally:
        parent.terminate()
        parent.wait(timeout=5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        check(Path(tmp))
    print("PASS: terminal git commit finishes on :wq and returns to the parent editor")
