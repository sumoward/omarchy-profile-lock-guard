# Omarchy Profile Lock Guard

![Preview](preview.png)

> **Styling:** The popup panel uses a Financial Times-inspired look — paper `#fff1e5`, cards `#fff7ef`, ink `#33302e`, muted `#66605c`, claret `#990f3d`, teal `#0d7680`, rules `#ccc1b7`, and Georgia display headings with clean rules. The bar widget itself stays tasteful and theme-aware, and theme status colours are kept for urgent semantics. `preview.png` predates this restyle and is stale until it is recaptured on Omarchy; there is no preview-generation script in this repo.

I built **Profile Lock Guard** as an Omarchy Quattro bar-widget and background watcher plugin that catches stale Chromium and Electron `SingletonLock` files before they cause a silent browser launch failure.

## Why this exists

When a Chromium-based browser (Chrome, Chromium, Brave, Edge, Vivaldi) or Electron app (Obsidian, VS Code, Discord) has a `SingletonLock` symlink pointing to another hostname—after `hostnamectl set-hostname`, a cloned VM, or a restored home directory—it exits silently with status `21` and opens no window because Omarchy does not ship `zenity`, `kdialog`, or `xmessage` for Chromium's recovery dialog.

Upstream Omarchy (`omarchy setup hostname`) handles renames made through its own command, but not renames outside it or cloned/restored profiles. See [omacom/omarchy#22352](https://github.com/omacom/omarchy/discussions/22352).

## What it does

- **Scans all Chromium & Electron profiles** 1–2 levels under `$XDG_CONFIG_HOME` (matching upstream Omarchy's lock discovery), plus Flatpak profiles under `~/.var/app/*/config` and any configured `extra_dirs`.
- **Verifies socket liveness** before flagging a lock: checks `SingletonSocket` with a non-blocking `AF_UNIX` connect, so a live browser is never flagged or touched.
- **Guards shared/network filesystems**: detects NFS/CIFS/SMB/SSHFS mounts via `/proc/mounts`, warns in the UI, never auto-unlocks them, and requires `--allow-shared-fs` on the CLI.
- **Interactive desktop notifications**: notifies which old hostname and PID hold the lock and offers a one-click **Unlock profile** action via `notify-send --action` (falling back to `omarchy-notification-send`).
- **Two safe unlock modes**:
  - `remove` (default): removes only the `SingletonLock`, `SingletonSocket`, and `SingletonCookie` symlinks after re-verifying liveness right before unlinking.
  - `repoint`: atomically re-points `SingletonLock` to `<current-host>-<pid>` so Chromium reclaims it cleanly on next launch.
- **Resets failed `omarchy-browser-prewarm.service`** after unlocking so browser prewarm recovers without a reboot.

## Install

### Omarchy plugin marketplace / CLI

```bash
omarchy plugin add https://github.com/sumoward/omarchy-profile-lock-guard --enable
```

### From a local clone

```bash
git clone https://github.com/sumoward/omarchy-profile-lock-guard.git
cd omarchy-profile-lock-guard
./install.sh
```

To enable the background watcher at login via systemd:

```bash
omarchy-profile-lock-guard install-service --enable
```

## Bar widget controls

- **Left-click**: open the popup panel (inspect stale locks, unlock individually or all at once, scan, toggle watcher/notifications/Flatpak/auto-unlock, install systemd service).
- **Right-click**: run `scan --notify` immediately.
- **Middle-click**: unlock all local stale profile locks.

## CLI usage

```bash
omarchy-profile-lock-guard scan [--json] [--notify]
omarchy-profile-lock-guard unlock <profile-dir> | --all [--mode remove|repoint] [--dry-run] [--allow-shared-fs]
omarchy-profile-lock-guard watch [--interval 15] [--once]
omarchy-profile-lock-guard status [--json]
omarchy-profile-lock-guard start | stop | toggle
omarchy-profile-lock-guard set-config <key> <value>
omarchy-profile-lock-guard install-service [--enable]
omarchy-profile-lock-guard uninstall-service
```

## Uninstall

```bash
omarchy-profile-lock-guard uninstall-service
omarchy plugin remove sumoward.profile-lock-guard
```

Or from a local clone:

```bash
./uninstall.sh
```

## Development & checks

```bash
make check
```

## License

MIT — see [LICENSE](LICENSE).

## Documentation

- Wiki seed (to be published to the GitHub wiki): [wiki/Home.md](wiki/Home.md); once published: https://github.com/sumoward/omarchy-profile-lock-guard/wiki
- Contributing: [CONTRIBUTING.md](CONTRIBUTING.md)
- Security: [SECURITY.md](SECURITY.md)
- Code of conduct: [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)

## Styling

Financial Times look and feel: salmon paper (`#fff1e5`), dark ink (`#33302e`), claret (`#990f3d`) and teal (`#0d7680`) accents, clean rules and serif display headings. Status colours for warnings/errors are retained. Preview images may need recapture on Omarchy to reflect the current styling.
