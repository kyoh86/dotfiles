# Repository Guidelines

## Communication Preferences

- Responses from Codex should be in Japanese unless quoting code or fixed English terms.

## Shared Context

- Shared cross-agent working context lives in `.kyoh86-context/` and must remain untracked.
- Read `.kyoh86-context/task.md` and `.kyoh86-context/handoff.md` at the start of work if they exist.
- Update `.kyoh86-context/handoff.md` and `.kyoh86-context/state.json` at the end of work when cross-agent handoff is useful.
- Treat `.kyoh86-context/` as a short-lived work buffer, not a knowledge base. Keep only the current task state.
- Never write secrets, tokens, cookies, SSH material, or machine-local credentials into `.kyoh86-context/`.
- Use caveman-style handoff writing: no preamble, no politeness, no history dump, one fact per line, preserve file paths and commands verbatim.
- Keep handoff sections fixed and short: `Goal`, `Done`, `Facts`, `Suspects`, `Next`.
- Keep each handoff section to at most 3 lines. If it grows, compress it instead of appending.

## Setup

```bash
# Clone and setup dotfiles
git clone --bare https://github.com/kyoh86/dotfiles $HOME/dev/gh/kyoh86/dotfiles
git -C $HOME/dev/gh/kyoh86/dotfiles worktree add $HOME/dev/gh/kyoh86/dotfiles/.wt/main
cd $HOME/dev/gh/kyoh86/dotfiles/.wt/main

# Arch Linux (WSL)
./setup/arch

# Ubuntu 24 (WSL)
./setup/ubuntu24
```

## Project Structure & Module Organization

- `nvim/lua/` contains the Neovim modules and plugin setup. Editor and integration tests live in `nvim/tests/`.
- `setup/` includes OS-specific bootstrap steps (`arch`, `ubuntu24`, `darwin`) and helper docs like `another_git.md`; keep new provisioning steps in this tree.
- `bin/` provides small helper scripts; `dotfiles-agent/` builds a Docker image used as a GitHub credential helper.
- Other dotfile folders (`zsh`, `wezterm`, `git`, `gh`, etc.) mirror the target configuration locations; place new configs alongside related tools to keep the layout predictable.

## Architecture

### Zsh Configuration

- Entry point: `zsh/.zshrc` → loads `zsh/part/_init.zsh`
- Configuration files are auto-compiled to `zsh/.zshrc.zwc` for performance
- Loading order in `zsh/part/_init.zsh`: history → prompt → completion → highlight → misc → notify → title → source → various tool configurations

### Neovim Configuration Architecture

Neovim uses a modular Lua architecture:

1. **Entry point**: `nvim/init.lua` loads `kyoh86.root.preload` and `kyoh86.root.plugin`

2. **Preload** (`nvim/lua/kyoh86/root/preload.lua`):
   - Provides `kyoh86.ensure(spec, callback, failed)` for safe module loading with callbacks
   - Provides `kyoh86.lazydir(name)` to get lazy.nvim plugin paths
   - Auto-loads all `lua/kyoh86/conf/*.lua` via `vim.cmd.runtime()`

3. **Plugin system** (`nvim/lua/kyoh86/root/plugin.lua`):
   - Uses lazy.nvim for plugin management
   - Imports plugins from `lua/kyoh86/plug/*.lua`

4. **Configuration structure**:
   - `lua/kyoh86/conf/*.lua`: Core Neovim settings (auto-loaded by preload)
   - `lua/kyoh86/plug/*.lua`: Plugin specifications for lazy.nvim
   - `lua/kyoh86/lib/`: Utility libraries
   - `lua/kyoh86/poc/`: Proof-of-concept/experimental features

### Neovim Proxy

`dotfiles-tool/nvim-proxy/` contains the shared Go services for tmux, zsh, Git, and Codex. Neovim connects over MessagePack-RPC. See [the proxy README](dotfiles-tool/nvim-proxy/README.md) for installation and testing.

### Mise Configuration

- Configuration: `mise/config.toml`
- Installs LSP servers, tools, and language runtimes
- Hooks generate shell completions for various tools

## Build, Test, and Development Commands

- Run `go test ./nvim-proxy` from `dotfiles-tool/` to build and check the proxy package.
- Format changed Lua files with `stylua --config-path stylua/stylua.toml <files>`.

## Coding Style & Naming Conventions

- Lua uses 2-space indentation (see `stylua/stylua.toml`); keep configuration tables narrow and group plugin settings per file.
- File and directory names stay lowercase with hyphens or underscores. Match existing patterns such as `lua/<namespace>/...`.

## Testing Guidelines

- Run Lua tests from the repository root with `nvim --headless -u NONE -i NONE -l nvim/tests/<name>_test.lua`.
- Run the tmux and session integration tests as described in the proxy README. The session test requires ports 37125 and 37126 in its own environment.
- Prefer small, isolated tests that mock editor interactions; avoid relying on machine-specific state.

## Commit & Pull Request Guidelines

- Commit messages are short and imperative (e.g., `update plugins`, `fix denops env`); group related changes together.
- Before opening a PR, run the tests for the changed components and check Lua formatting with StyLua.
- PRs should summarize scope, mention affected platforms (e.g., WSL, macOS), and note any manual steps (`setup/` scripts, new env vars). Link related issues when applicable.
