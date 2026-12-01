import Testing

@testable import AirvolCore

@Suite struct CommandTests {
    @Test(
        arguments: [
            ([], Command.run),
            (["--status"], .status),
            (["--help"], .help),
            (["-h"], .help),
            (["--status", "--help"], .help),
            (["extra", "-h"], .help),
            (["--bogus"], .invalid("unrecognized argument '--bogus'")),
            (["--status", "extra"], .invalid("unrecognized argument 'extra'")),
            (["extra"], .invalid("unrecognized argument 'extra'")),
            (["--status", "--status"], .invalid("unrecognized argument '--status'")),
        ] as [([String], Command)])
    func parse(arguments: [String], expected: Command) {
        #expect(Command.parse(arguments) == expected)
    }
}
