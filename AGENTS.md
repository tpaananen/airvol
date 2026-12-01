# Agent guide for airvol

airvol caps the AirPods volume and centers the balance when they connect on macOS. There are two implementations:

- `native/`: Swift package, the main implementation. Runs as a per-user LaunchAgent installed by `install.sh`.
- `hammerspoon/`: the original Lua script for Hammerspoon. Maintenance only, do not sync new implementations to the `init.lua`.

## Git

- Do not commit, push or pull.
- Do not create, switch or delete branches.
- Leave all changes uncommitted in the working tree for the user to review.
- When user asks for a commit message, use short descriptive message, title starts with feat:, fix:, doc:, chore: etc.

## Build and test

Run from `native/`:

```sh
make test     # Swift Testing suites; required to pass after every change
make build    # release build
make status   # read the current output device through the real CoreAudio adapter
make run      # run in the foreground; changes the volume of connected AirPods
```

- Only the Command Line Tools are required, not Xcode. The Makefile adds the Swift Testing paths and uses `--build-system native`, because the default build system fails on Command Line Tools-only setups.
- Do not run `./install.sh` (without `--help` or `--status`), `make run` or `launchctl` commands unless the user asks: they change the user's audio settings or login items.

## Architecture

- `Sources/AirvolCore/Rules.swift`: pure decision functions. All decisions belong here.
- `Sources/AirvolCore/VolumeGuard.swift`: per-connection state. Reads devices, calls `Rules`, applies the result. No decisions of its own.
- `Sources/AirvolCore/Ports.swift`: protocols for audio, timers, logging and notifications. The core never imports CoreAudio or AppKit.
- `Sources/airvol/`: thin adapters for CoreAudio, dispatch, unified log and notifications, plus `main.swift`.
- All runtime work runs on one serial `DispatchQueue`. Keep it that way instead of adding locks.
- Settings come from the `com.airvol` defaults domain through `Config`. A new setting needs a default, an override key, validation in `problems()`, a test and a row in the README table.

## Code style

- Use plain constructs (structs, enums, `final class`, `switch`). Avoid clever generics, custom operators and result builders.
- Small functions that do one thing. Prefer pure functions: values in, value out, no side effects.
- Comments: a short `///` doc comment on types and non-obvious functions, written in a formal, direct tone. Inline comments only for non-obvious things (CoreAudio codes, macOS quirks). Do not restate the code.
- Keep log message texts stable; tests and users' log filters depend on them.

## Tests

- Work test-first: write or update a failing test, then implement.
- Test `Rules` directly with plain values, using `@Test(arguments:)` for tables.
- Test `VolumeGuard` scenarios through `Harness` in `Tests/AirvolCoreTests/Fakes.swift` (fake audio system, virtual clock). Do not use real timers or sleeps in tests.
- Real adapters have no unit tests. Check them with `make status`.

## Docs

- Update `README.md` when behavior, settings, install steps or commands change.
- Markdown must pass markdownlint: blank lines around headings, lists and code fences, and a language on every fence. Run `markdownlint-cli2` from the repo root; rules are in `.markdownlint-cli2.jsonc` (line length off, `CLAUDE.md` ignored).

## Done when

- `make test` passes.
- `make build` succeeds.
- `make status` still reads the current device.
- `markdownlint-cli2` reports no issues.
