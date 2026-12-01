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
BUILD_FLAGS := --build-system native

.PHONY: test build run status clean

test:
	$(SWIFT) test $(BUILD_FLAGS) $(TEST_FLAGS)

build:
	$(SWIFT) build $(BUILD_FLAGS) -c release

run:
	$(SWIFT) run $(BUILD_FLAGS) airvol

status:
	$(SWIFT) run $(BUILD_FLAGS) airvol --status

clean:
	rm -rf .build
