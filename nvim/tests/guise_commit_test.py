"""Exercise Git's editor wait in two panes of a private tmux server."""
import os
from pathlib import Path
import shlex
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

    def tmux(*args):
        return run("tmux", "-S", str(tmp / "tmux.sock"), "-f", "/dev/null", *args)

    def expr(code):
        return run("nvim", "--headless", "--server", addr, "--remote-expr", code)

    init = tmp / "init.lua"
    init.write_text("""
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
    parent = tmux("new-session", "-dP", "-F", "#{pane_id}", "-s", "test", "-c", str(repo),
                  shlex.join(["nvim", "-u", str(init), "-i", "NONE", "--listen", addr]))
    try:
        wait_for(lambda: Path(addr).exists() and expr("!empty($GUISE_ADDRESS)") == "1", "guise did not start")
        shell = tmux("split-window", "-dP", "-F", "#{pane_id}", "-t", parent, "-c", str(repo))
        for var in ("GUISE_ADDRESS", "EDITOR"):
            read_var = shlex.join(["nvim", "--headless", "--server", addr, "--remote-expr", f"${var}"])
            tmux("send-keys", "-t", shell, "-l", f'export {var}="$({read_var})"')
            tmux("send-keys", "-t", shell, "Enter")

        def commit(message):
            done = tmp / "committed"
            tmux("select-pane", "-t", shell)
            tmux("send-keys", "-t", shell, "-l", 'git commit --allow-empty && touch "$HOME/committed"')
            tmux("send-keys", "-t", shell, "Enter")
            wait_for(lambda: expr("expand('%:t') ==# 'COMMIT_EDITMSG' && &bufhidden ==# 'wipe'") == "1",
                     "Git did not reach the parent's editor")
            assert tmux("display-message", "-p", "-t", "test", "#{pane_id}") == parent
            tmux("send-keys", "-t", parent, "gg", "O", message, "Escape", ":wq", "Enter")
            wait_for(done.exists, "Git did not finish after :wq")
            assert run("git", "log", "-1", "--format=%s") == message
            done.unlink()

        original = expr("win_getid()")
        commit("from empty editor")
        assert expr("win_getid()") == original and expr("bufname()") == ""
        expr("execute('edit notes.txt | call setline(1, \"unsaved\")')")
        commit("keep my work")
        assert expr("win_getid()") == original
        assert expr("expand('%:t') ==# 'notes.txt' && &modified && getline(1) ==# 'unsaved'") == "1"
        assert expr("tabpagenr('$') == 1 && winnr('$') == 1") == "1"

        expr("execute('write | edit .git/COMMIT_EDITMSG')")
        commit("reuse open message")
        assert expr("tabpagenr('$') == 1 && winnr('$') == 1 && bufname() ==# ''") == "1"
    finally:
        tmux("kill-server")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        check(Path(tmp))
    print("PASS: tmux git commit finishes on :wq and returns to the parent editor")
