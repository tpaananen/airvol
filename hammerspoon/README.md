# airvol for Hammerspoon

This is the original Hammerspoon implementation. The native version described in the [root README](../README.md) does the same thing without third-party software and is recommended.

Hammerspoon script to set the AirPods initial volume to the desired level (or lower) instead of the default level 50.0 that macOS sets on MacBooks. See [The problem](../README.md#the-problem) for background.

## Important

Please test with your devices carefully with proper volume levels. This script is provided as is without any warranty or guarantee to work with your devices. Use at your own risk.

Do not run this script and the native airvol agent at the same time.

## How it works

[init.lua](init.lua) tries to force the initial volume level to your desired level using retries if it detects that the call to set the volume is not respected by macOS. If the initial volume level reported by the device is less than the desired level, then that level is kept. The balance is also centered and guarded for 30 seconds after connect.

## Installation

- Install Hammerspoon for macOS, see instructions in their repository: <https://github.com/Hammerspoon/hammerspoon>.
  If you want Hammerspoon to start when you log in, you need to set that also manually.
- Save [init.lua](init.lua) file to `~/.hammerspoon/init.lua`
- Review the script mentioned above
  - Check and set desired initial volume level in init.lua file! You can adjust the other parameters also if needed.
- Start Hammerspoon and load the script.

You can monitor the behavior of the script by looking at the console output of Hammerspoon. Open console from Hammerspoon menu icon -> `Console...`. The script also writes to the macOS unified log; the commands are in the comment at the top of [init.lua](init.lua).

The script will "notify" you by putting out a soft alert that the volume has been set when it's set and the same for total failure.

## Credits

Originally found from this [Reddit post](https://www.reddit.com/r/MacOS/comments/16wkyvu/comment/n6tli2g) and modified to contain the retry logic etc. when I noticed that the initial set may not succeed.
