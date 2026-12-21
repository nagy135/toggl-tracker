APP := .build/Toggl Tracker.app
DEST := $(HOME)/Applications/Toggl Tracker.app
BIN_DIR ?= $(HOME)/.local/bin
SIGN_IDENTITY ?= -
# Opt in once with KEEP_ACCOUNT=1 after approving a local build for CLI use.
HELPER := Contents/Helpers/Account.app
CATALOGUE := Contents/Helpers/Toggl Catalogue.app
CATALOGUE_SOURCES := $(addprefix Sources/Tracker/,AccountHelper.swift Changes.swift Demo.swift Models.swift Service.swift TaskCatalogue.swift)
KEEP_ACCOUNT ?= $(if $(wildcard $(HOME)/Applications/Toggl?Tracker.app/$(HELPER)/Contents/Info.plist),1,0)

.PHONY: build run install test
build:
	swift build -c release
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources" .build/Tracker.iconset
	cp "$$(swift build -c release --show-bin-path)/toggl-tracker" "$(APP)/Contents/MacOS/toggl-tracker"
	cp Resources/Info.plist "$(APP)/Contents/"
	swift Resources/Icon.swift .build/Tracker.iconset
	iconutil -c icns .build/Tracker.iconset -o "$(APP)/Contents/Resources/Tracker.icns"
	rm -rf "$(APP)/$(HELPER)" "$(APP)/$(CATALOGUE)"
ifeq ($(KEEP_ACCOUNT),1)
	@set -e; src="$(DEST)/$(HELPER)"; test -d "$$src" || src="$(DEST)"; \
	  codesign --verify --strict "$$src"; \
	  mkdir -p "$(APP)/Contents/Helpers"; ditto "$$src" "$(APP)/$(HELPER)"
	@set -e; src="$(DEST)/$(CATALOGUE)"; dst="$(APP)/$(CATALOGUE)"; \
	  if test -d "$$src"; then \
	    codesign --verify --strict "$$src"; ditto "$$src" "$$dst"; \
	  else \
	    mkdir -p "$$dst/Contents/MacOS"; cp Resources/CatalogueInfo.plist "$$dst/Contents/Info.plist"; \
	    MACOSX_DEPLOYMENT_TARGET=14.0 swiftc -parse-as-library -O Resources/CatalogueHelper.swift $(CATALOGUE_SOURCES) -o "$$dst/Contents/MacOS/toggl-catalogue"; \
	    codesign --force --sign "$(SIGN_IDENTITY)" --options runtime "$$dst"; \
	  fi
endif
	codesign --force --sign "$(SIGN_IDENTITY)" --options runtime "$(APP)"
	codesign --verify --deep --strict "$(APP)"

install: build
	mkdir -p "$(HOME)/Applications" "$(BIN_DIR)"
	@if test -d "$(DEST)/$(HELPER)" && ! test -d "$(APP)/$(HELPER)"; then echo "Move the existing app aside before removing its account helper."; exit 1; fi
	ditto "$(APP)" "$(DEST)"
	codesign --verify --deep --strict "$(DEST)"
	ln -sfn "$(DEST)/Contents/MacOS/toggl-tracker" "$(BIN_DIR)/toggl-tracker"

run: build
	open "$(APP)"

test:
	swift test
