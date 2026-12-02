# Agent guide for airvol

airvol caps the AirPods volume and centers the balance when they connect on macOS. It is a Swift package at the repo root and runs as a per-user LaunchAgent installed by `install.sh`.

## Git

- Do not commit, push or pull.
- Do not create, switch or delete branches.
- Leave all changes uncommitted in the working tree for the user to review.
- When user asks for a commit message, use short descriptive message, title starts with feat:, fix:, doc:, chore: etc.

## Build and test

Run from the repo root:

```sh
make test     # Swift Testing suites; required to pass after every change
make coverage # line coverage of AirvolCore
make lint     # swift format lint --strict; required to pass after every change
make format   # apply swift format to Package.swift, Sources and Tests
make build    # release build
make status   # read the current output device through the real CoreAudio adapter
make run      # run in the foreground; changes the volume of connected AirPods
```

- Only the Command Line Tools are required, not Xcode. The Makefile adds the Swift Testing paths and defaults to `--build-system native`, because the default build system fails on Command Line Tools-only setups. The default build system also fails intermittently there (the Swift Testing macro plugin is not found on a fresh build), so `install.sh` always uses the Makefile default. The Makefile filters out SwiftPM's deprecation warning for the native build system. `BUILD_FLAGS` overrides the build system (`make test BUILD_FLAGS=`); CI uses that, so the Makefile is the only place build flags live.
- CI (`.github/workflows/ci.yml`) runs `make lint`, `make test`, `make build` and markdownlint on pushes to `main` and on pull requests.
- Do not run `./install.sh` (without `--help` or `--status`), `make run` or `launchctl` commands unless the user asks: they change the user's audio settings or login items.

## Architecture

- `Sources/AirvolCore/Rules.swift`: pure decision functions. All decisions belong here.
- `Sources/AirvolCore/RuleTypes.swift`: the value types that `Rules` takes and returns.
- `Sources/AirvolCore/Messages.swift`: alert and log texts that more than one place formats.
- `Sources/AirvolCore/VolumeGuard*.swift`: reads devices, calls `Rules`, applies the result. No decisions of its own. `VolumeGuard.swift` handles device changes, `+Enforcement` the initial passes, `+Guard` the guard window and settle checks; `Connection.swift` holds the per-connection state.
- `Sources/AirvolCore/Ports.swift`: protocols for audio, timers, logging and notifications. The core never imports CoreAudio or AppKit.
- `Sources/AirvolCore/Command.swift`: command-line argument parsing.
- `Sources/airvol/`: the executable. `main.swift` only parses the command and dispatches; `Agent.swift` is the composition root that wires `VolumeGuard` to the adapters. One file per adapter (CoreAudio, dispatch, unified log, notifications, wake events), plus `StatusCommand.swift`, `Signals.swift` and `Usage.swift`.
- All runtime work runs on one serial `DispatchQueue`. Keep it that way instead of adding locks.
- Settings come from the `com.airvol` defaults domain through `Config`. A new setting needs a default, an override key, validation in `problems()`, a test and a row in the README table.

## Code style

- Use plain constructs (structs, enums, `final class`, `switch`). Avoid clever generics, custom operators and result builders.
- Formatting is `swift format` (`make format`, rules in `.swift-format`): 4 spaces, 120 columns.
- Small functions that do one thing. Prefer pure functions: values in, value out, no side effects.
- Comments: a short `///` doc comment on types and non-obvious functions, written in a formal, direct tone. Inline comments only for non-obvious things (CoreAudio codes, macOS quirks). Do not restate the code.
- Keep log message texts stable; tests and users' log filters depend on them.

## Tests

- Work test-first: write or update a failing test, then implement.
- Test `Rules` directly with plain values, using `@Test(arguments:)` for tables.
- Test `VolumeGuard` scenarios through `Harness` in `Tests/AirvolCoreTests/Support/` (fake audio system, virtual clock, recorders). Do not use real timers or sleeps in tests.
- Real adapters have no unit tests. Check them with `make status`.

## Docs

- Update `README.md` when behavior, settings, install steps or commands change.
- Markdown must pass markdownlint: blank lines around headings, lists and code fences, and a language on every fence. Run `markdownlint-cli2` from the repo root; rules are in `.markdownlint-cli2.jsonc` (line length off, `CLAUDE.md` ignored).

## Done when

- `make test` passes.
- `make lint` passes.
- `make build` succeeds.
- `make status` still reads the current device.
- `markdownlint-cli2` reports no issues.
