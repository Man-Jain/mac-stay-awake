# StayAwake (`mac-stay-awake`)

A native macOS menu bar app (**StayAwake.app**) and synced CLI that keeps your Mac awake — including when you want the machine to stay running with the lid closed or as a headless remote server.

Powered by macOS `caffeinate`, `pmset`, native `DisplayServices` brightness control, and built-in AppleSMC fan control.

## Mac App (`StayAwake.app`)

### Install

Download the latest release from [GitHub Releases](https://github.com/Man-Jain/mac-stay-awake/releases/latest), unzip it, and move `StayAwake.app` to `/Applications`:

```bash
# If macOS Gatekeeper blocks the ad-hoc signed build on first open:
xattr -dr com.apple.quarantine /Applications/StayAwake.app
```

### Build from source

Requires macOS 14+ and Swift (Command Line Tools or Xcode):

```bash
./scripts/build-app.sh
open build/StayAwake.app
```

To install into `/Applications`:

```bash
cp -R build/StayAwake.app /Applications/StayAwake.app
```

### App Features

- **Menu bar & floating Control Center**: Frosted-glass HUD with continuous rounded corners, live countdown in the menu bar, pin-to-screen toggle, and right-click quick actions.
- **3 Power Modes**:
  - **Standard** — Blocks display, idle, disk, and AC sleep via `caffeinate -dims`.
  - **Lid-Down** — Adds `pmset -a disablesleep 1` so the Mac stays awake with the lid closed without needing an external monitor.
  - **Remote** — Headless mode (`caffeinate -ims` + Lid-Down + Tailscale `up` + dims internal display to `0%` via native `DisplayServices` + AppleSMC fan cooling).
- **Built-in AppleSMC Fan Control & Telemetry**: Control fan speed with presets (`Auto`, `50%`, `75%`, `Max`, or `Custom` slider) and view live fan RPM and CPU temperature right inside the app — zero external `only-fans` or `smc` dependencies required. Automatically restores macOS automatic fan control on Stop or Quit.
- **One-Time Passwordless Setup**: Optional 1-click `/etc/sudoers.d/stay-awake` setup scoped strictly to `pmset` and the bundled `stay-awake-fan` helper so Lid-Down and Remote mode toggle with zero repeated password prompts.
- **Timers & Live Diagnostics**: Quick duration pills (`∞`, `15m`, `30m`, `1h`, `2h`, `4h`, `Custom`), live `pmset -g assertions` and session log drawer, Launch at Login (`SMAppService`), and two-way sync with the CLI via `~/.local/state/stay-awake/`.

## Lid closed & Remote mode — what to expect

macOS is designed to sleep when you close the lid:

1. **Standard** — Uses `caffeinate -dims` to block idle, display, and disk sleep. Works when the lid is open, on AC, or in **clamshell mode** (external display + power + keyboard/mouse).
2. **Lid-Down** — Disables system sleep via `pmset -a disablesleep 1`. If reverting `disablesleep 0` ever fails on Stop, `~/.local/state/stay-awake/liddown` is kept and the UI/status clearly warns you with a one-click **Revert** action.
3. **Remote** — Keeps your Mac reachable headless over SSH/remote desktop:
   - **Tailscale**: Checks status / runs `tailscale up` (never runs `tailscale down` on Stop so you stay reachable).
   - **Display dimmed**: Uses native `DisplayServices.framework` (with `brightness` CLI fallback) to dim to `0%` without locking the screen, and restores exact brightness on Stop.
   - **AppleSMC cooling**: Defaults to `Max` (customizable) and restores automatic system fan control on Stop.

Apple does not officially support "lid closed, internal display only, still running" — use Lid-Down and Remote modes only when you understand battery and thermal tradeoffs.

## How it compares to Amphetamine

| Feature | Amphetamine | StayAwake |
|---------|-------------|-----------|
| Prevent idle sleep | Yes | Yes (`caffeinate`) |
| Menu bar & HUD UI | Yes | Yes (`StayAwake.app`) |
| CLI & SSH automation | No | Yes (`bin/stay-awake`, state-synced) |
| Lid-closed without external display | Limited | Yes (`pmset disablesleep` + recovery guard) |
| Built-in fan & thermal control | No | Yes (AppleSMC presets + live RPM/temp) |
| Headless remote mode | No | Yes (Tailscale + `0%` dim + cooling) |

## CLI (`bin/stay-awake`)

A standalone Bash script is also included for terminal/SSH workflows and shares the same `~/.local/state/stay-awake/` state directory as the Mac app:

```bash
chmod +x bin/stay-awake
ln -sf "$(pwd)/bin/stay-awake" /usr/local/bin/stay-awake   # optional
```

| Command | Description |
|---------|-------------|
| `stay-awake start` | Block display, idle, disk, and AC system sleep via `caffeinate -dims` |
| `stay-awake start --liddown` | Also run `sudo pmset -a disablesleep 1` (reverted on `stop`) |
| `stay-awake start --remotemode` | Headless remote (liddown + tailscale + brightness + fans) |
| `stay-awake start -t 3600` | Auto-stop after 3600 seconds |
| `stay-awake stop` | End session and revert sleep, display, and fan settings |
| `stay-awake status` | Show session and power assertions |
| `stay-awake toggle` | Start or stop |

## Files

- `StayAwakeApp/`: Native SwiftUI macOS app + `StayAwakeSMC` + `StayAwakeFanHelper`
- `scripts/build-app.sh`: Builds `build/StayAwake.app`, bundles `stay-awake-fan`, and generates `AppIcon.icns`
- `bin/stay-awake`: Synced CLI script
- `~/.local/state/stay-awake/`: Shared state directory (PID, flags, saved brightness, logs)

## Uninstall

```bash
stay-awake stop
rm -rf /Applications/StayAwake.app
rm -rf ~/.local/state/stay-awake
rm -f /usr/local/bin/stay-awake       # if linked
sudo rm -f /etc/sudoers.d/stay-awake   # if 1-time passwordless setup was enabled
```
