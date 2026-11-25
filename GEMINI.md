# Gemini向けリポジトリガイドライン

このドキュメントは、このリポジトリを操作する上でのGemini向けガイドラインです。

## 基本方針

- あなたとのやり取りは、特に指定がない限り日本語で行います。
- このリポジトリは、様々なツールやアプリケーションの設定ファイル（dotfiles）を管理するものです。変更を加える際は、既存の構造やスタイルを尊重してください。

## プロジェクト構造

- `nvim/`: Neovimの設定が含まれます。
    - `tests/`: Neovim の Lua テストと外部クライアントとの結合テスト。
    - `lua/`: Luaモジュールとプラグイン設定。
- `dotfiles-tool/nvim-proxy/` に tmux・zsh・Git・Codex と Neovim をつなぐ Go サービスがあります。
- `setup/`: OS固有の初期設定スクリプト（`arch`, `ubuntu24`, `darwin`など）。
- `bin/`: 小さなヘルパースクリプト。
- `dotfiles-agent/`: GitHubの認証情報ヘルパーとして機能するDockerイメージをビルドします。
- その他（`zsh`, `wezterm`, `git`, `gh`など）: 各ツールの設定ファイルが格納されています。新しい設定を追加する場合は、関連するツールのディレクトリに配置してください。

## ビルド、テスト、開発コマンド

- `dotfiles-tool/` で `go test ./nvim-proxy` を実行するとプロキシをビルド・チェックできます。
- Lua ファイルは `stylua --config-path stylua/stylua.toml <files>` でフォーマットします。

## コーディングスタイル

- **Lua:** 2スペースインデントを使用します（`stylua/stylua.toml`参照）。
- **ファイル名:** 小文字のスネークケースまたはケバブケースを使用し、既存の命名規則に従ってください。

## テストのガイドライン

- Lua のテストはリポジトリのルートで `nvim --headless -u NONE -i NONE -l nvim/tests/<name>_test.lua` を実行します。
- tmux・zsh・Git・MCP の結合テストは [nvim-proxy の手順](dotfiles-tool/nvim-proxy/README.md) に従います。

## コミットとプルリクエスト

- コミットメッセージは短く、命令形で記述します（例: `feat: 新機能を追加`, `fix: denopsの環境変数を修正`）。
- プルリクエストを作成する前に、変更した部分のテストと Lua のフォーマットチェックを実行してください。
- プルリクエストの概要では、変更範囲、影響を受けるプラットフォーム（WSL, macOSなど）、手動での手順（`setup/`のスクリプト実行など）を記述してください。
