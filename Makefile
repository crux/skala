# skala. Settings shared with the scripts live in release.env.
# Recipes call the scripts through bash: Google Drive can drop the executable bit.
include release.env

VERSION ?=
APP     := build/$(APP_NAME).app
BIN     := $(APP)/Contents/MacOS/$(APP_NAME)
INSTALL := $(HOME)/Applications/$(APP_NAME).app
SOURCES := $(wildcard Sources/Skala/*.swift)
ICON    := $(wildcard packaging/macos/AppIcon.icon/icon.json packaging/macos/AppIcon.icon/Assets/*)
# A new commit changes the version from git, so the local app is built again.
GITREFS := $(wildcard .git/HEAD .git/refs/heads/*)

.DEFAULT_GOAL := help

help: ## list the targets
	@awk 'BEGIN{FS=":.*##"} /^[a-zA-Z0-9_-]+:.*##/{printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

build: $(BIN) ## build build/Skala.app (release build, ad-hoc signed, version from git)

$(BIN): Package.swift $(SOURCES) $(ICON) $(GITREFS) packaging/macos/Info.plist stations.example.json release.env scripts/build-app.sh scripts/version.sh
	bash scripts/build-app.sh

icon-preview: ## render the app icon, light and dark, and open it
	bash scripts/icon-preview.sh

run: $(BIN) ## build, then run the app in the foreground with its log
	bash scripts/run.sh

test: ## run the unit tests
	swift test

check: test ## the gate of CI and of every release: build and run the tests

install: $(INSTALL)/Contents/MacOS/$(APP_NAME) ## copy the app to ~/Applications

$(INSTALL)/Contents/MacOS/$(APP_NAME): $(BIN) scripts/install.sh
	bash scripts/install.sh

dmg: require-version ## build dist/Skala-VERSION.dmg and its .sha256 (CI, on a release tag)
	bash scripts/dist.sh "$(VERSION)"

dmg-dev: ## build dist/Skala-dev.dmg, the dev channel (CI, on every push to main)
	bash scripts/dist.sh dev

release: ## tag vVERSION on main and push it; CI builds and publishes the release
	@bash scripts/release.sh "$(VERSION)"

publish: require-version ## create the GitHub release from dist/ (CI)
	bash scripts/publish.sh "$(VERSION)"

publish-dev: ## replace the pre-release "dev" with dist/Skala-dev.dmg (CI)
	bash scripts/publish-dev.sh

require-version:
	@test -n "$(VERSION)" || { echo "VERSION is required: make $(MAKECMDGOALS) VERSION=x.y.z" >&2; exit 1; }

clean: ## remove the build output
	rm -rf build .build dist

.PHONY: help build run test check install dmg dmg-dev release publish publish-dev require-version clean icon-preview
