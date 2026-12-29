# Homelab

A small native macOS app that watches the devices of a private network, written in
[Blood](https://github.com/anomalyco/blood). It is a layer on top of [Tailscale](https://tailscale.com):
Tailscale says which devices there are, and SSH gives the details of the servers among them.
Beyond that, nothing is installed on the servers.

## What it does

- **Devices**: a card for every device of the tailnet, with how this Mac reaches it, the traffic
  between them, and when an offline one was last seen. Servers and this Mac also show CPU, memory,
  storage and uptime. Click a server to open its pages. Without Tailscale, the last known devices stay.
- **Several servers**: the sidebar lists them, and the pages of the open one show under its name. Pick
  another to switch, or click the open one to go back to the devices. Each server keeps its own polling,
  alerts and terminal.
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
- **Menu bar**: an icon tinted by status (amber for warnings, red for critical or offline) with
  host status, CPU, memory, temperature, alerts, shortcuts, and **Open at Login**. Closing the
  window keeps the app in the menu bar.

Shortcuts: ⌘0 shows the devices, ⌘1 to ⌘5 switch pages, ⌘R refreshes, ⌘T opens the terminal, ⇧⌘B toggles the sidebar.

## Setup

Tailscale must run on this Mac. There is no list of servers to keep: a Linux device of the tailnet is a
server once `~/.ssh/config` has a `Host` entry whose `HostName` is its Tailscale address or name.

```
Host nas
    HostName 100.64.0.2
    User me
```

`ssh <host>` must work without a password prompt (key auth), and `sudo -n systemctl …` must work for
restarts and power actions. `HOMELAB_HOST=a,b` picks the servers for one run, on the tailnet or not.

```sh
blood build && ./homelab       # dev build
scripts/bundle.sh              # dist/Homelab.app, signed for this Mac only
scripts/bundle.sh --install    # also replaces /Applications/Homelab.app (the old one goes to the Trash)
```

Then pick "Open at Login" in the menu bar. It needs macOS 15 and Blood 0.0.25.

The app shares one SSH connection (`ControlMaster`, socket `~/.ssh/homelab-*`), so a poll adds
nothing to the server's journal after the first login. The poll script runs in the shell alone; disks and failed
services, which take other programs, are read once in four polls.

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

Scenes: `overview`, `services`, `logs`, `alerts`, `power`, `add`, `offline`, `terminal`, `history`, `servers`, `devices`, `untailed`. Add `--light` for the light theme.

There are no threads. SSH runs as child processes whose pipes wake the UI loop in `src/main.blood`.

| Path | What it holds |
| --- | --- |
| `src/main.blood` | Entry point and the window loop |
| `src/state/` | State and actions (`app`), the devices (`devices`), reading Tailscale (`tailnet`, the only file that knows it), one server (`server`), server scripts and parsing (`model`), alert rules (`alerts`), limits and snoozes (`settings`), the longer charts (`history`), sample data for the scenes (`demo`) |
| `src/io/` | SSH jobs (`remote`), terminal session (`term`), saved files (`store`) |
| `src/ui/` | Window, pages, dialogs, charts, menu-bar item (`tray`) |
| `native/homelab_mac.m` | Menu bar, Open at Login, child processes, this Mac's readings |
| `scripts/bundle.sh` | Builds and installs `Homelab.app` |
