# minlnx1 の動画共有とバックアップ

WSL の SSH 設定にある `minlnx1` を使う。正本は `/srv/media`、バックアップ先は `/srv/backup`。既存の NTFS を UUID でマウントし、正本は `kyoh86` が更新できる。バックアップ先には root だけがアクセスできる。

## 初回の配置とドライラン

WSL で Ansible とマウント用のコレクションを準備し、このディレクトリから実行する。

```sh
pipx install ansible-core
ansible-galaxy collection install ansible.posix
ansible-playbook -i inventory.ini playbook.yml -K
```

`host_vars/minlnx1.yml` の `media_backup_enabled: false` ではタイマーは停止し、サービスを手動で起動するとドライランになる。次のコマンドで両方のマウントを検証し、コピー対象を確認する。

```sh
ssh -t minlnx1 'sudo systemctl start media-backup.service && sudo journalctl -b -u media-backup.service --no-pager'
```

## 定期バックアップ

`media_backup_enabled` を `true` にして同じ Playbook を再適用すると、`media_backup_calendar` の時刻に実コピーする。電源が落ちていて逃した回は次回起動後に実行する。rsync は新規ファイルとサイズが異なるファイルをコピーし、バックアップ先だけにあるファイルを保持する。

```sh
ansible-playbook -i inventory.ini playbook.yml -K
ssh minlnx1 systemctl list-timers media-backup.timer
```

SSD を交換するときは、対象をアンマウントしてから `host_vars/minlnx1.yml` の UUID を更新する。各実行時に、サービスは両方のマウント先と UUID の組み合わせを確認する。

## VLC から動画を開く

SSD の設定が済んだホストには、WSL のこのディレクトリから Samba だけを適用できる。続いて初回だけ、SSH の端末で `kyoh86` の SMB パスワードを設定する。

```sh
ansible-playbook -i inventory.ini playbook.yml --tags samba -K
ssh -t minlnx1 'sudo smbpasswd -a kyoh86'
```

自宅 LAN 上の VLC で「ローカルネットワーク」から SMB サーバー `192.168.0.3` に接続し、ユーザー `kyoh86` と設定した SMB パスワードで `media` を開く。共有 URL は `smb://192.168.0.3/media`。Windows のエクスプローラーからは `\\192.168.0.3\media` を開き、動画を VLC で再生できる。

SMB で認証した `kyoh86` は `media` 内のファイルを追加・編集・削除できる。接続時に動画用 SSD の UUID を照合する。接続元の範囲は `media_lan_cidr` で設定する。
