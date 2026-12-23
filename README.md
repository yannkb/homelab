# Homelab

A small native macOS dashboard for a homelab server (a Raspberry Pi here), written in
[Blood](https://github.com/anomalyco/blood).
Everything goes over SSH; nothing is installed on the server.

*Written with AI.*

## What it does

- **Overview**: host, OS and kernel, CPU, memory and temperature with about 5 minutes of history, load,
  uptime, swap, power (under-voltage), network throughput, every disk, and a services summary.
- **Services**: systemd services, and Docker containers when Docker is installed. Start, stop, restart, view logs. Remove a
  container. Add a container (`docker run -d --restart unless-stopped`). Containers declared in
  the NixOS config (`docker-<name>.service`) are controlled through systemd and can't be removed
  here; change them in the Nix config instead. "Apps" shows long-running services; "All" adds
  one-shot jobs and system plumbing.
- **Logs**: the systemd journal (whole system or one service, filtered by level) or a
  container's output. "Follow" reloads every 3 s.
- **Alerts**: unreachable, temperature, disk, memory, load, failed services, unhealthy
  containers, under-voltage. New alerts post a macOS notification. Alerts already true at launch
  are shown but don't notify.
- **Power**: restart or shut down, after a confirmation.
- **Terminal**: an SSH session inside the app (`ssh -tt <host>` in a local PTY, xterm-256color,
  scrollback with the trackpad). "Open in kitty" opens one in kitty or Terminal.app.
- **NixOS**: version, generation, generation history, the auto-upgrade schedule, and
  **Apply config**, which starts the server's own `nixos-upgrade.service` (fetch `main` of the config
  repo, build, switch) and streams its output.
- **Menu bar**: an icon tinted by status (amber for warnings, red for critical or offline) with
  host status, CPU, memory, temperature, alerts, shortcuts, and **Open at Login**. Closing the
  window keeps the app in the menu bar.

Shortcuts: ⌘1 to ⌘6 switch pages, ⌘R refreshes, ⌘T opens the terminal, ⇧⌘B toggles the sidebar.

## Setup

The server must be reachable with `ssh <host>` without a password prompt (key auth), and
`sudo -n systemctl …` must work for restarts and power actions. The host defaults to `jellypi`
from `~/.ssh/config`; set `HOMELAB_HOST` to use another one.

```sh
blood build && ./homelab       # dev build
scripts/bundle.sh              # dist/Homelab.app, signed for this Mac only
scripts/bundle.sh --install    # also replaces /Applications/Homelab.app (the old one goes to the Trash)
```

Then pick "Open at Login" in the menu bar. It needs macOS 15 and Blood 0.0.19.

The app shares one SSH connection (`ControlMaster`, socket `~/.ssh/homelab-*`), so a poll costs a
few milliseconds and adds nothing to the server's journal after the first login.

## Development

```sh
blood test                                                          # parsing, alert rules, state, clicks and keys
./homelab --headless-daemon --snap out.png --scene services         # still with sample data, no server needed
./homelab --headless-daemon --snap out.png --page logs              # still of the live server after 9 s
```

Scenes: `overview`, `services`, `logs`, `alerts`, `power`, `add`, `offline`, `terminal`, `nixos`. Add `--light` for the
light theme.

There are no threads. SSH runs as child processes whose pipes wake the UI loop in `main.blood`.

| File | What it holds |
| --- | --- |
| `model.blood`, `alerts.blood` | Shell scripts for the server, parsing, alert rules |
| `app.blood` | State and actions |
| `remote.blood`, `term.blood` | SSH jobs, terminal session |
| `window.blood`, `pages.blood`, `panes.blood`, `look.blood`, `chart.blood` | UI |
| `tray.blood`, `native/homelab_mac.m` | Menu bar, Open at Login, child processes |
| `demo.blood` | Sample data for the scenes |
