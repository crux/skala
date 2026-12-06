# skala. Settings shared with the scripts live in release.env.
include release.env

VERSION ?= 0.0.0
APP     := build/$(APP_NAME).app
BIN     := $(APP)/Contents/MacOS/$(APP_NAME)
INSTALL := $(HOME)/Applications/$(APP_NAME).app
SOURCES := $(wildcard Sources/Skala/*.swift)
ICON    := $(wildcard packaging/macos/AppIcon.icon/icon.json packaging/macos/AppIcon.icon/Assets/*)

.DEFAULT_GOAL := help

help: ## list the targets
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z0-9_-]+:.*##/{printf "  %-10s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

build: $(BIN) ## build build/Skala.app (release build, ad-hoc signed)

$(BIN): Package.swift $(SOURCES) $(ICON) packaging/macos/Info.plist stations.example.json release.env scripts/build-app.sh
	scripts/build-app.sh $(VERSION)

icon-preview: ## render the app icon, light and dark, and open it
	scripts/icon-preview.sh

run: $(BIN) ## build, then run the app in the foreground with its log
	scripts/run.sh

test: ## run the unit tests
	swift test

install: $(INSTALL)/Contents/MacOS/$(APP_NAME) ## copy the app to ~/Applications

$(INSTALL)/Contents/MacOS/$(APP_NAME): $(BIN) scripts/install.sh
	scripts/install.sh

clean: ## remove the build output
	rm -rf build .build

.PHONY: help build run test install clean icon-preview
