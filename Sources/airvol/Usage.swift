/// Help text for `--help` and for rejected arguments.
let usage = """
    Usage: airvol [--status | --help]

    Caps the volume and centers the balance when AirPods become the default output.
    Without options, runs until stopped (normally started by launchd).

      --status   print the current default output device and exit
      --help     show this help

    Settings: defaults write com.airvol <key> <value>   (see README)
    Logs:     /usr/bin/log stream --style compact --predicate 'subsystem == "com.airvol"'
    """
