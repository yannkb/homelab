# Homelab

A small native macOS dashboard for homelab servers (a Raspberry Pi here), written in
[Blood](https://github.com/anomalyco/blood).
Everything goes over SSH; nothing is installed on the servers.

*Written with AI.*

## What it does

- **Several servers**: switch between them in the sidebar. Each one keeps its own polling, alerts and
  terminal. Add or remove them with the rack button at the top of the sidebar.
- **Overview**: host, OS and kernel, CPU, memory, temperature and network over 5 minutes, 24 hours or
  7 days, the processes using the most CPU or memory, load, uptime, swap, power (under-voltage),
  every disk, and a services summary.
- **Services**: systemd services, and Docker containers when Docker is installed. Start, stop, restart, view logs. Remove a
  container. Add a container (`docker run -d --restart unless-stopped`). Containers run by a
  systemd unit (`docker-<name>.service`) are controlled through systemd and can't be removed here. "Apps" shows long-running services; "All" adds
  one-shot jobs and system plumbing. A compass button opens the web page of a service, when it has one
  that answers from this Mac.
- **Logs**: the systemd journal (whole system or one service, filtered by level) or a
  container's output. "Follow" reloads every 3 s.
- **Alerts**: unreachable, temperature, disk, memory, load, failed services, unhealthy
  containers, under-voltage. New alerts post a macOS notification. Alerts already true at launch
  are shown but don't notify. Snooze an alert for an hour, a day or a week; a snoozed warning still
  comes back if it turns critical. The limits are set on the Alerts page, for every server at once.
- **Power**: restart or shut down, after a confirmation.
- **Terminal**: an SSH session inside the app (`ssh -tt <host>` in a local PTY, xterm-256color,
  scrollback with the trackpad). "Open in kitty" opens one in kitty or Terminal.app.
- **Downloads**: shown when [aria2](https://aria2.github.io) runs on the server with its RPC on. Progress, speed,
  time left and free space; add a magnet link or an address, pause, resume, remove, clear the finished
  ones. A finished or failed download posts a macOS notification. The app calls aria2 from the server
  over SSH, so the RPC port can stay closed and the secret stays there. It needs `curl` and `pgrep`.
- **Menu bar**: an icon tinted by status (amber for warnings, red for critical or offline) with
  host status, CPU, memory, temperature, alerts, shortcuts, and **Open at Login**. Closing the
  window keeps the app in the menu bar.

Shortcuts: ⌘1 to ⌘6 switch pages, ⌘R refreshes, ⌘T opens the terminal, ⇧⌘B toggles the sidebar.

## Setup

Each server must be reachable with `ssh <host>` without a password prompt (key auth), and
`sudo -n systemctl …` must work for restarts and power actions. The first run shows `jellypi` from
`~/.ssh/config`; add your own servers in the app. `HOMELAB_HOST=a,b` replaces the list for one run.

```sh
blood build && ./homelab       # dev build
scripts/bundle.sh              # dist/Homelab.app, signed for this Mac only
scripts/bundle.sh --install    # also replaces /Applications/Homelab.app (the old one goes to the Trash)
```

Then pick "Open at Login" in the menu bar. It needs macOS 15 and Blood 0.0.19.

The app shares one SSH connection (`ControlMaster`, socket `~/.ssh/homelab-*`), so a poll costs a
few milliseconds and adds nothing to the server's journal after the first login.

To find web pages, the app runs `sudo -n ss` on the server at launch, on refresh and when a service
starts or stops, then tries the open ports from this Mac. Without that right, services get no link;
containers still do. A server behind a jump host gets none.

Settings and history stay on this Mac, in `~/Library/Application Support/Homelab`: one line per server
per minute, kept for a week. Nothing is recorded while the app is closed or the Mac sleeps, and the
charts show a gap.

## Development

```sh
blood test                                                          # parsing, alert rules, state, clicks and keys
./homelab --headless-daemon --snap out.png --scene services         # still with sample data, no server needed
./homelab --headless-daemon --snap out.png --page logs              # still of the live server after 9 s
```

Scenes: `overview`, `services`, `logs`, `alerts`, `power`, `add`, `offline`, `terminal`, `history`, `servers`, `downloads`, `add-download`. Add `--light` for the light theme.

There are no threads. SSH runs as child processes whose pipes wake the UI loop in `src/main.blood`.

| Path | What it holds |
| --- | --- |
| `src/main.blood` | Entry point and the window loop |
| `src/state/` | State and actions (`app`), one server (`server`), server scripts and parsing (`model`), alert rules (`alerts`), limits and snoozes (`settings`), aria2 (`downloads`), the longer charts (`history`), sample data for the scenes (`demo`) |
| `src/io/` | SSH jobs (`remote`), terminal session (`term`), saved files (`store`) |
| `src/ui/` | Window, pages (`downloads` has its own file), dialogs, charts, menu-bar item (`tray`) |
| `native/homelab_mac.m` | Menu bar, Open at Login, child processes |
| `scripts/bundle.sh` | Builds and installs `Homelab.app` |
