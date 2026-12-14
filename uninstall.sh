#!/bin/bash
set -euo pipefail

root=$(realpath -- "$(dirname -- "${BASH_SOURCE[0]}")")
config=${XDG_CONFIG_HOME:-$HOME/.config}
bin=$HOME/.local/bin/omarchy-profile-lock-guard
program=$HOME/.local/share/omarchy-profile-lock-guard/omarchy-profile-lock-guard
plugin=sumoward.profile-lock-guard

"$root/omarchy-profile-lock-guard" uninstall-service >/dev/null 2>&1 || true
"$root/omarchy-profile-lock-guard" stop >/dev/null 2>&1 || true

if [[ -L $bin && $(readlink -- "$bin") == "$program" ]]; then
  rm -f -- "$bin" "$program"
  rmdir -- "${program%/*}" 2>/dev/null || true
fi

if [[ -e $config/omarchy/plugins/$plugin ]]; then
  omarchy plugin remove "$plugin" --yes
fi

printf 'Removed Profile Lock Guard. Your configuration under %s/omarchy/profile-lock-guard was kept.\n' "$config"
