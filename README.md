# stay-awake

A small CLI that mimics [Amphetamine](https://apps.apple.com/app/amphetamine/id937984704) — it keeps your Mac from sleeping, including when you want the machine to stay on with the lid closed.

It uses macOS built-in tools (`caffeinate` and optionally `pmset`). No install dependencies beyond macOS.

## Quick start

```bash
cd stay-awake
chmod +x bin/stay-awake

# Keep Mac awake (foreground-style daemon via caffeinate)
./bin/stay-awake start

# Check status
./bin/stay-awake status

# Stop
./bin/stay-awake stop
```

Optional: add to your PATH:

```bash
ln -sf "$(pwd)/bin/stay-awake" /usr/local/bin/stay-awake
```

## Commands

| Command | Description |
|---------|-------------|
| `stay-awake start` | Block display, idle, disk, and AC system sleep via `caffeinate -dims` |
| `stay-awake start --liddown` | Also run `sudo pmset -a disablesleep 1` (strongest; reverted on `stop`) |
| `stay-awake start --remotemode` | Headless remote (liddown + tailscale + brightness + fans) — prints a **factual summary** of what succeeded |
| `stay-awake start -t 3600` | Auto-stop after 3600 seconds |
| `stay-awake stop` | End session; reverts remotemode pieces; runs `sudo pmset -a disablesleep 0` when liddown was used — **the `liddown` state file stays until that succeeds**, so status stays truthful if sudo fails |
| `stay-awake status` | Show session and power assertions |
| `stay-awake toggle` | Start or stop |

## Lid closed — what to expect

macOS is designed to sleep when you close the lid. This tool raises **power assertions** so the system resists sleep:

1. **Default (`start`)** — Same idea as Amphetamine’s standard session: `caffeinate` blocks idle/display/disk sleep. Works well when the lid is open, on AC, or in **clamshell mode** (external display + power + keyboard/mouse).

2. **Liddown (`start --liddown`)** — Disables system sleep via `pmset`. Often needed if you want the Mac to stay on with the lid closed **without** clamshell setup. Requires your password once for `sudo`. **`stay-awake stop`** runs `sudo pmset -a disablesleep 0` to undo it; if that command fails (e.g. wrong password), **`~/.local/state/stay-awake/liddown` is kept** and `stay-awake status` keeps showing liddown — fix with `sudo pmset -a disablesleep 0`, then delete the file or run `stay-awake stop` again.

Apple does not officially support “lid closed, internal display only, still running” — use liddown mode only when you understand battery/heat tradeoffs.

## Remote mode (`--remotemode`)

For using the Mac as a headless server with the lid closed (SSH, remote desktop, etc.):

```bash
stay-awake start --remotemode
```

This enables:

1. **Tailscale** — Runs `tailscale up` (finds `tailscale` on `PATH` or the [Mac app](https://tailscale.com/download/mac) CLI). Failures log a warning but do not abort remote mode. **`stay-awake stop` does not run `tailscale down`** so you stay reachable.
2. **Liddown** — `sudo pmset -a disablesleep 1` (same as `--liddown`)
3. **Display dimmed** — `brightness 0` when [brightness](https://github.com/nriley/brightness) is installed (`brew install brightness`). Does **not** use `displaysleepnow` (that can lock the Mac).
4. **Max fans** (optional) — Only if **`only-fans`** ([Apple Silicon](https://github.com/ryanshahine/only-fans)) or an Intel **`smc`** fan tool is installed. Otherwise fans stay on normal macOS automatic control and a warning is printed.

`stay-awake stop` restores sleep settings, restores only-fans/smc if they were used, and restores brightness if saved.

## How it compares to Amphetamine

| Feature | Amphetamine | stay-awake |
|---------|-------------|------------|
| Prevent idle sleep | Yes | Yes (`caffeinate`) |
| Menu bar UI | Yes | No (CLI only) |
| Schedules / triggers | Yes | No (use `-t` for simple timer) |
| Lid-closed / clamshell | Yes | Partial (`--liddown` + caffeinate) |

## Mac App (`StayAwake.app`)

A native SwiftUI menu bar & floating Control Center app (`StayAwake.app`) is included in [`StayAwakeApp/`](StayAwakeApp/).

- **Menu bar + floating rounded HUD**: Sleek frosted-glass window with continuous rounded corners, live countdown badge, mode cards (`Standard`, `Lid-Down`, `Remote`), custom timer presets, live `pmset` & assertion diagnostics, and Launch at Login (`SMAppService`).
- **Touch ID / Admin elevation**: `Lid-Down` and `Remote` modes prompt via the native macOS authentication dialog (`osascript` administrator privileges) when `sudo -n` is unavailable.
- **CLI synced**: Reads and writes the same `~/.local/state/stay-awake/` state files as `bin/stay-awake`, so sessions started in the app or CLI stay in sync.

### Build & Run the Mac App

```bash
./scripts/build-app.sh
open build/StayAwake.app
```

To install into `/Applications`:

```bash
cp -R build/StayAwake.app /Applications/StayAwake.app
```

## Files

- `bin/stay-awake`: CLI script
- `StayAwakeApp/`: Native SwiftUI macOS app package
- `scripts/build-app.sh`: Builds `build/StayAwake.app` and generates `AppIcon.icns`
- State: `~/.local/state/stay-awake/` (PID, logs)

## Uninstall

```bash
stay-awake stop
rm -rf ~/.local/state/stay-awake
rm -f /usr/local/bin/stay-awake   # if you linked it
```
