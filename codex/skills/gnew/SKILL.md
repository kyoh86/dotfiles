---
name: gnew
description: gogh v5 で新しいリポジトリを作り、その worktree で独立した Codex CLI チャットを開く。
---

# gnew

1. 名前が指定されていなければ、リモートとローカルに作成するリポジトリ名を聞く。短い名前の host・owner は gogh の設定に従う。
2. `gogh new -- "$repo"` を実行する。公開範囲も gogh の設定に従い、非公開の指定があれば `--private`、公開なら `--private=false` を `--` の前に渡す。途中で失敗した場合は、リモート作成・clone・作成後フックのどこまで成功したかを確認してから続きを扱う。
3. `gogh worktree list --format json -- "$repo"` の各行から作成先の `path` を取得する。作成時に `repo=alias` を指定した場合はローカル側の参照名で検索する。複数あればブランチとパスを示して選んでもらう。空なら作成結果とエラーを伝える。
4. 同梱の [チャット操作スクリプト](../gcd/scripts/chat.py) を `python3 <スクリプトの絶対パス> start "$path"` として実行し、[同じ画面で開く手順](../gcd/SKILL.md#チャットを開く)に従う。
