# minlnx2 のサービス用SSD

USB-SSD（ESD-EYB）の既存のNTFSを、UUIDで `/srv/services` にマウントする。マウント中は `kyoh86` が読み書き・実行できる。SSDを外した状態でもUbuntuは起動できる。

WSLでこのディレクトリから実行する。

```sh
ansible-galaxy collection install ansible.posix
ansible-playbook -i inventory.ini playbook.yml -K
ssh minlnx2 'findmnt -n --mountpoint /srv/services -o TARGET,SOURCE,UUID,OPTIONS'
```

表示されたUUIDが `CE72845172843FE7` なら配置先が使える。各サービスのデプロイ先には `/srv/services/<サービス名>` を指定する。SSDの交換時は、旧SSDをアンマウントしてから `host_vars/minlnx2.yml` のUUIDを更新する。
