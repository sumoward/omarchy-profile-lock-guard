#!/bin/bash
set -euo pipefail

root=$(realpath -- "$(dirname -- "${BASH_SOURCE[0]}")")
config=${XDG_CONFIG_HOME:-$HOME/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/profile-lock-guard
bin=$HOME/.local/bin/omarchy-profile-lock-guard
program=$HOME/.local/share/omarchy-profile-lock-guard/omarchy-profile-lock-guard
plugin=sumoward.profile-lock-guard
mode=${1:-auto}

if [[ $mode == auto ]]; then
  if command -v omarchy-plugin-add >/dev/null || command -v omarchy >/dev/null; then
    mode=native
  elif [[ -f $config/waybar/config.jsonc ]]; then
    mode=waybar
  else
    mode=cli
  fi
fi

if [[ $# -gt 1 || ( $mode != native && $mode != waybar && $mode != cli ) ]]; then
  echo 'Usage: ./install.sh [native|waybar|cli]' >&2
  exit 2
fi

if [[ ( -e $bin || -L $bin ) && $(readlink -- "$bin" || true) != "$program" ]]; then
  printf 'Refusing to overwrite %s\n' "$bin" >&2
  exit 1
fi
if [[ ( -e $program || -L $program ) && ! -L $bin ]]; then
  printf 'Refusing to overwrite %s\n' "$program" >&2
  exit 1
fi

mkdir -p -- "${bin%/*}" "${program%/*}" "$state"
staged_program=$(mktemp -- "${program%/*}/.omarchy-profile-lock-guard.XXXXXX")
trap 'rm -f -- "$staged_program"' EXIT
install -m 0755 -- "$root/omarchy-profile-lock-guard" "$staged_program"
mv -fT -- "$staged_program" "$program"
trap - EXIT
if [[ ! -L $bin ]]; then
  ln -s -- "$program" "$bin"
fi

if command -v systemctl >/dev/null && systemctl --user is-active --quiet omarchy-profile-lock-guard.service 2>/dev/null; then
  systemctl --user restart omarchy-profile-lock-guard.service || true
elif [[ -f $state/daemon.pid ]]; then
  daemon_pid=$(cat -- "$state/daemon.pid" 2>/dev/null || true)
  if [[ $daemon_pid =~ ^[0-9]+$ ]] && kill -0 -- "$daemon_pid" 2>/dev/null; then
    cmdline=$(tr '\0' ' ' <"/proc/$daemon_pid/cmdline" 2>/dev/null || true)
    if [[ $cmdline == *"--interval"* ]]; then
      printf 'Note: foreground watcher (PID %s) is still running with custom flags; restart it to use the updated binary.\n' "$daemon_pid" >&2
    elif "$program" stop >/dev/null 2>&1; then
      "$program" start >/dev/null 2>&1 || true
    fi
  fi
fi

if [[ $mode == native ]]; then
  if [[ -e $config/omarchy/plugins/$plugin ]]; then
    omarchy plugin enable "$plugin"
  else
    omarchy plugin add "$root" --enable --yes
  fi
fi

printf 'Installed Profile Lock Guard (%s). Run %s --help for commands.\n' "$mode" "$bin"
