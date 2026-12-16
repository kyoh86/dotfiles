#!/bin/sh

_source_part env
_source_part nvim_proxy

_source_part zsh_history
_source_part zsh_prompt
_source_part zsh_completion
_source_part zsh_highlight
_source_part zsh_misc
_source_part zsh_notify_done
_source_part zsh_title

_source_part zsh_source

_source_part aws_ec2
_source_part aws_ssm
_source_part aws_completion
_source_part claude
_source_part codex
_source_part gcloud
_source_part gpg
_source_part homebrew
_source_part ls
_source_part nvim_startuptime
_source_part pnpm
_source_part sdkman
_source_part tool
_source_part zmv

_source_part util/nvim_env
_source_part util/update
_source_part util/backup_east
_source_part util/git_status_unsaved

if [[ -n "$NVTERM_COMMANDS" ]]; then
  path=("$NVTERM_COMMANDS" ${path:#"$NVTERM_COMMANDS"})
fi
