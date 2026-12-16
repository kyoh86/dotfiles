---
name: gcd
description: gogh v5 管理下の既存リポジトリと worktree を選び、同じ Codex CLI 画面で新しいチャットを開くか、その場所の既存の agent を再開する。
---

# gcd

指定済みのリポジトリ・ブランチ・チャットは選び直さず、残った選択だけを Codex の入力欄で尋ねる。

1. `gogh list --limit -1 --format json` の各行の `path`（host/owner/name）からリポジトリを選ぶ。指定済みなら照合し、候補が多ければ名前や owner で絞って、区別できる候補をチャット内で提示する。
2. 選んだ完全な参照名で `gogh worktree list --limit -1 --format json --pattern "$repo"` を実行する。各行の `branch` と `path` を組にして扱う。複数あれば選んでもらい、detached HEAD なら短い `commit` とパスで区別する。1 件ならその場所を使い、0 件ならそこで止める。
3. [chat.py](scripts/chat.py) を `python3 <スクリプトの絶対パス> list "$path"` で実行し、選んだ worktree の「新しいチャット」と既存の agent を提示する。タイトル、最初の依頼、更新日時で候補を区別する。続きを見るには `--cursor` に `nextCursor` を渡す。新規が指定されていれば一覧は省略する。
4. 新規が選ばれた場合は、同じスクリプトを `start "$path"` で実行する。既存なら選ばれた ID を使う。既存の候補が最後まで 0 件なら新しいチャットを開く。特定の agent の再開を依頼された場合は、該当する候補が見つからなかったことを伝える。

## チャットを開く

対象の絶対パスと、今の Codex 入力欄に貼る `/resume <ID>` を示す。ディレクトリ選択が表示されたら `Use session directory` を選ぶ。切り替え後は `/pwd` で確認できる。

`-C` 付きで起動した場合など、再開先のディレクトリが固定されているときは、同じ画面で `/new` → `/cd <対象の絶対パス>` → `/resume <ID>` の順に実行するよう案内する。`/new` の checkout 選択では現在の worktree を使う。
