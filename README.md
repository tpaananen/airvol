# airvol

airvol is a small native macOS background agent that sets AirPods to a safe starting volume (20 by default) when they connect, instead of the 50 that macOS often picks, and keeps the left/right balance centered.

## Important

Please test with your devices carefully with proper volume levels. This software is provided as is without any warranty or guarantee to work with your devices. Use at your own risk.

## The problem

### Issue with Macbooks

Macbook Air / Pro sets the initial volume level 50.0 for AirPods Pro 2 and 3 / Max (that's what I have, maybe also with other AirPods).
This could potentially lead to hearing damage especially with young kids if parents are not monitoring the levels when setting up the devices for their kids.

### How to reproduce the issue?

1. Turn off Macbook bluetooth device
2. Turn on Macbook bluetooth device
3. Connect AirPods to Macbook (either manually or let them connect automatically depending on your settings)
4. See that volume is set to 50, slider position is in the middle
   - Sometimes the volume is set properly to other than 50, but most of the times for me it is set to 50.0.

### Workaround

Since Apple is refusing to fix this years old major issue (I have personally reported this multiple times), we are forced to work around the issue by using 3rd party tools.
If you are seeing this issue with your devices, please report the issue via [Apple's feedback channels](https://www.apple.com/feedback/). If more people report, maybe they begin to respect people's hearing and physical well-being.

## How it works

When a device whose name contains "airpods" becomes the default output:

- The volume is lowered to the target if it is higher. A quieter starting level is kept. This happens only at connect, so later manual changes stick.
- macOS often ignores or reverts the first change, so airvol re-checks with increasing delays (up to 10 attempts, about 10 s) and only declares success after two good checks in a row.
- The balance is centered at connect and kept centered for 30 s (macOS sometimes restores an old value), with at most 5 corrections. A drift in this window is corrected by setting the other ear to the level of the ear that changed, so a lowered ear is not raised back up. When both ears changed, both are set to the quieter level. A raised ear is followed too, so the volume can go above the target during the window; the cap applies only at connect. If macOS ignores the per-ear change twice, airvol centers the balance instead, which raises the quieter ear. After the window, manual balance changes are left alone.
- Waking or unlocking the Mac with the same AirPods still connected changes nothing.
- A notification appears only when the volume or balance could not be set. Successful connects are logged without a notification.

It uses CoreAudio directly and runs as a per-user LaunchAgent. No third-party software is needed.

## Install

Requirements: macOS 14 or later and the Swift toolchain. The Command Line Tools are enough:

```sh
xcode-select --install
```

Then:

```sh
git clone https://github.com/tpaananen/airvol.git
cd airvol
./install.sh                # runs tests, builds, installs and starts the agent
```

The installer copies the binary to `~/Library/Application Support/airvol/` and the agent definition to `~/Library/LaunchAgents/com.airvol.agent.plist`. The agent starts at login and is restarted if it stops.

| Command                            | What it does                                        |
| ---------------------------------- | --------------------------------------------------- |
| `./install.sh --volume 15`         | Sets the target volume, then installs               |
| `./install.sh --skip-tests`        | Installs without running the test suite             |
| `./install.sh --status`            | Shows the agent state and the current output device |
| `./install.sh --uninstall`         | Stops and removes airvol (settings are kept)        |
| `./install.sh --uninstall --purge` | Also deletes the settings                           |

Re-run `./install.sh` after pulling updates.

## Configuration

Settings are read from the `com.airvol` defaults domain when the agent starts:

```sh
defaults write com.airvol targetVolume -int 15
launchctl kickstart -k gui/$(id -u)/com.airvol.agent   # restart to apply
```

| Key                | Type   | Default | Meaning                                                            |
| ------------------ | ------ | ------- | ------------------------------------------------------------------ |
| `targetVolume`     | int    | 20      | Volume cap at connect (0–100)                                      |
| `deviceName`       | string | airpods | Case-insensitive part of the device name to act on                 |
| `maxAttempts`      | int    | 10      | Enforcement checks before giving up                                |
| `retryDelay`       | float  | 0.2     | First retry delay in seconds, doubles each attempt                 |
| `maxRetryDelay`    | float  | 1.5     | Upper limit for the retry delay                                    |
| `stablePasses`     | int    | 2       | Good checks in a row required for success                          |
| `targetBalance`    | float  | 0.5     | 0.0 = left, 0.5 = center, 1.0 = right                              |
| `balanceTolerance` | float  | 0.01    | Allowed balance difference (0.0 up to, not including, 0.5)         |
| `guardDuration`    | float  | 30      | Seconds after connect during which balance drift is corrected      |
| `maxCorrections`   | int    | 5       | Balance corrections per connection (0 or more)                     |
| `settleChecks`     | array  | 1, 3, 8 | Seconds after success to re-check the balance                      |
| `watchDebounce`    | float  | 0.3     | Seconds to let device events settle before re-checking (0 or more) |

Use the type shown in the table (`-int`, `-float`, `-string` or `-array`); a value stored with the wrong type counts as invalid. With invalid settings the agent logs each problem and stays idle without changing the volume. Fix the setting, or restore its default with `defaults delete com.airvol <key>`, then restart the agent with the `launchctl kickstart` command above.

## Logs

airvol writes to the macOS unified log under the subsystem `com.airvol`. Use the full path `/usr/bin/log`: in zsh, plain `log` is a shell builtin.

```sh
# follow live
/usr/bin/log stream --style compact --predicate 'subsystem == "com.airvol"'

# last hour
/usr/bin/log show --last 1h --style compact --predicate 'subsystem == "com.airvol"'
```

In Console.app, search for `subsystem:com.airvol` and press Start streaming. The log includes device names.

## Development

The Swift package lives at the repo root:

| Path                                    | Contents                                                                                                  |
| --------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `Sources/AirvolCore/Rules.swift`        | Pure decision functions: retry delays, balance, ear-matching and volume decisions, device-change handling |
| `Sources/AirvolCore/RuleTypes.swift`    | Value types that `Rules` takes and returns                                                                |
| `Sources/AirvolCore/Messages.swift`     | Alert and log texts                                                                                       |
| `Sources/AirvolCore/VolumeGuard*.swift` | Applies what `Rules` decides: device changes, enforcement and the guard window                            |
| `Sources/AirvolCore/Connection.swift`   | Per-connection state                                                                                      |
| `Sources/AirvolCore/Ports.swift`        | Protocols for audio, timers, logging and notifications                                                    |
| `Sources/AirvolCore/Command.swift`      | Command-line argument parsing                                                                             |
| `Sources/airvol/`                       | The executable: `main.swift`, the `Agent` composition root, and one file per macOS adapter                |
| `Tests/AirvolCoreTests/`                | Swift Testing tests with a fake audio system and a virtual clock                                          |

```sh
make test      # run the tests (adds the Swift Testing paths needed with Command Line Tools only)
make coverage  # run the tests and print line coverage of AirvolCore
make lint      # check formatting with swift format
make format    # apply swift format
make run       # run in the foreground, logs printed to the terminal
make status    # print the current output device, volume, balance and per-ear volumes
```
