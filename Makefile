APP := .build/Toggl Tracker.app
DEST := $(HOME)/Applications/Toggl Tracker.app
BIN_DIR ?= $(HOME)/.local/bin
SIGN_IDENTITY ?= -

.PHONY: build run install test
build:
	swift build -c release
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" .build/Tracker.iconset
	cp "$$(swift build -c release --show-bin-path)/toggl-tracker" "$(APP)/Contents/MacOS/toggl-tracker"
	cp Resources/Info.plist "$(APP)/Contents/"
	swift Resources/Icon.swift .build/Tracker.iconset
	iconutil -c icns .build/Tracker.iconset -o "$(APP)/Contents/Resources/Tracker.icns"
	codesign --force --sign "$(SIGN_IDENTITY)" --options runtime "$(APP)"
	codesign --verify --strict "$(APP)"

install: build
	mkdir -p "$(HOME)/Applications" "$(BIN_DIR)"
	ditto "$(APP)" "$(DEST)"
	ln -sfn "$(DEST)/Contents/MacOS/toggl-tracker" "$(BIN_DIR)/toggl-tracker"

run: build
	open "$(APP)"

test:
	swift test
