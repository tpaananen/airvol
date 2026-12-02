# Developer shortcuts. install.sh at the repo root is the user-facing installer.

# With Command Line Tools only (no Xcode), Swift Testing lives outside the default search paths.
CLT_DEV := /Library/Developer/CommandLineTools/Library/Developer
ifeq ($(shell xcode-select -p 2>/dev/null),/Library/Developer/CommandLineTools)
TEST_FLAGS := -Xswiftc -F -Xswiftc $(CLT_DEV)/Frameworks \
	-Xlinker -F -Xlinker $(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/usr/lib
endif

SWIFT := swift
# The default build system fails to start on some Command Line Tools-only setups.
# Override to use it: make test BUILD_FLAGS=
BUILD_FLAGS ?= --build-system native

# SwiftPM warns that --build-system native is deprecated and has no flag to silence it, so drop
# that line from stderr. stdout and swift's exit status are left untouched.
SHELL := /bin/bash
QUIET_NATIVE := 2> >(grep --line-buffered -v 'native. has been deprecated' >&2)

.PHONY: test coverage lint format build run status clean

test:
	$(SWIFT) test $(BUILD_FLAGS) $(TEST_FLAGS) $(QUIET_NATIVE)

# Line coverage of the core library; the executable's adapters have no unit tests by design.
coverage:
	$(SWIFT) test $(BUILD_FLAGS) $(TEST_FLAGS) --enable-code-coverage $(QUIET_NATIVE)
	BIN=$$($(SWIFT) build $(BUILD_FLAGS) --show-bin-path $(QUIET_NATIVE)) && xcrun llvm-cov report \
		"$$BIN/airvolPackageTests.xctest/Contents/MacOS/airvolPackageTests" \
		-instr-profile "$$BIN/codecov/default.profdata" \
		-ignore-filename-regex '(Tests|\.build)/'

# Formatting rules are in .swift-format.
lint:
	$(SWIFT) format lint --strict --recursive Package.swift Sources Tests

format:
	$(SWIFT) format format --in-place --recursive Package.swift Sources Tests

build:
	$(SWIFT) build $(BUILD_FLAGS) -c release $(QUIET_NATIVE)

run:
	$(SWIFT) run $(BUILD_FLAGS) airvol $(QUIET_NATIVE)

status:
	$(SWIFT) run $(BUILD_FLAGS) airvol --status $(QUIET_NATIVE)

clean:
	rm -rf .build
