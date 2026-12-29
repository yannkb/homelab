This is a Blood package (`package.blood` + `.blood` files).
Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and `blood guide list` for all topics.
Run `blood check` and `blood test` after edits (both auto-sync disk).
`scripts/hooks/pre-push` runs both on the last commit of each push. After cloning: `git config core.hooksPath scripts/hooks`.

Homelab is a layer on top of a private network (Tailscale today): it watches the devices in it.

## Goals

1. **Glanceable**: with 4 devices, every status shows without scrolling in the default 1120 × 760 window. Check: `./homelab --headless-daemon --snap out.png --scene devices`.
2. **Reliable**: a server that stops answering is marked offline after 2 failed polls, and alerts once. Check: `blood test`.
3. **Light on the servers**: nothing to install, and under 50 ms of CPU per poll (guess, not met yet). Measured on the Beelink on 28/12/2026, SSH included: 53 ms, and 85 ms for one poll in four; 42 ms of that is SSH and the shell starting. It was 241 ms. Check: run the script over SSH and read `cpu.stat` of the session's cgroup, and the time of process 1 in `/proc/1/stat`: what systemd does for the script counts too (1.4 s in one poll of four until 29/12/2026).
4. **Good-looking**: every scene reads well in the dark and light themes. Check: take the stills, with and without `--light`.

When they conflict: glanceable, then reliable, then light on the servers, then looks.

## Principles

- The private network says which devices exist, and `~/.ssh/config` how to log in. Decided against: a server list or an add form in the app.
- Only `src/state/tailnet.blood` knows Tailscale, so a similar tool could replace it. No support for a second one until it is needed.
- SSH carries everything. Decided against (28/12/2026): iroh, which needs a program of ours on each server and repeats what the private network already does.
- Devices is the way in; the pages of one server hold the details and the actions.
- One theme for the whole app. Decided against: wallpaper and glass.
- Pictures of devices are drawn in code. Decided against: product photos.
- Show only what a device reports. Decided against: guessing values, such as an iPhone's battery.
- No filters or search until there are too many devices to see at once.
