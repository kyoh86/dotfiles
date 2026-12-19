# Setup Ubuntu 24.04

## 1. Prepare Ubuntu 24.04 in WSL:

$ wsl --install --distribution Ubuntu-24.04 --no-launch

## 2. Move the virtual machine storage too another location.

If I need to move the virtual machine to another location, I can use the following command:

```console
$ wsl
$ mkdir -p E:\wsl\images
$ wsl --export Ubuntu-24.04 E:\wsl\images\Ubuntu-24.04.tar
$ wsl --unregister Ubuntu-24.04
$ wsl --import Ubuntu-24.04 E:\wsl\ubuntu24 E:\wsl\images\Ubuntu-24.04.tar
```

And then, you can start the virtual machine with the following command:

```console
$ wsl --distribution Ubuntu-24.04 --user kyoh86
```

## 3. Setup 

In Ubuntu:
$ git clone --bare https://github.com/kyoh86/dotfiles $HOME/dev/gh/kyoh86/dotfiles
$ git -C $HOME/dev/gh/kyoh86/dotfiles worktree add $HOME/dev/gh/kyoh86/dotfiles/.wt/main main
$ cd $HOME/dev/gh/kyoh86/dotfiles/.wt/main
$ ./setup/ubuntu24

### Codex Remote before Windows sign-in

The Windows boot task keeps Ubuntu running with `wsl.exe -d Ubuntu -u kyoh86 --exec sleep infinity`. Ubuntu enables `codex-remote.service` under `multi-user.target` and starts the managed daemon as `kyoh86` before `ssh.service`. If an app-server is already running during setup, the service takes over on the next Ubuntu boot.

After boot, check `systemctl status codex-remote.service` and `codex app-server daemon version`. The unit reports `active (exited)` after the launcher finishes. The version output for the running managed server includes `"backend":"pid"`. Startup errors are in `journalctl -b -u codex-remote.service`.

## 4. Link to hosts

In Ubuntu:
```console
$ ln -s /mnt/c/Users/xxxxx /home/kyoh86/Host
```
