/// What the executable was asked to do, parsed from its command-line arguments.
public enum Command: Equatable, Sendable {
    /// Run until stopped; the launch agent starts airvol this way.
    case run
    /// Print the current default output device and exit.
    case status
    case help
    /// The arguments were not accepted; the message names the first rejected argument.
    case invalid(String)

    /// Parses the arguments without the program name. `--help` or `-h` anywhere wins;
    /// otherwise only no arguments or exactly `--status` are accepted.
    public static func parse(_ arguments: [String]) -> Command {
        if arguments.contains("--help") || arguments.contains("-h") { return .help }
        if arguments.isEmpty { return .run }
        if arguments == ["--status"] { return .status }
        let rejected = arguments[0] == "--status" ? arguments[1] : arguments[0]
        return .invalid("unrecognized argument '\(rejected)'")
    }
}
