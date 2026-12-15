# Signing with a fixed identity keeps macOS privacy permissions across rebuilds. Everything is
# signed with the Developer ID (hardened runtime, secure timestamp) so it can be notarized.
VERSION := $(shell sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml)
BIN := target/release/tinylogi
APP := target/Tinylogi.app
ZIP := target/Tinylogi-$(VERSION).zip
BUNDLE_ID := com.devoidsoftware.tinylogi
IDENTITY ?= Developer ID Application: Devoid Software LLC (C8X88F6UXB)
# notarytool credentials stored with `xcrun notarytool store-credentials tinylogi-notary`.
NOTARY_PROFILE ?= tinylogi-notary
SIGN := codesign -f -s "$(IDENTITY)" -i $(BUNDLE_ID) --options runtime --timestamp
TAG := v$(VERSION)
TAP ?= ../homebrew-tap
CASK := $(TAP)/Casks/tinylogi.rb

.PHONY: build app icon notarize dist release dev log

# Sign a fresh copy and move it into place: macOS caches signatures per file, and a binary
# rewritten in place gets killed at launch (OS_REASON_CODESIGNING).
build:
	cargo build --release
	cp $(BIN) $(BIN).new
	$(SIGN) $(BIN).new
	mv -f $(BIN).new $(BIN)

app: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	sed 's/VERSION/$(VERSION)/' macos/Info.plist > $(APP)/Contents/Info.plist
	cp macos/AppIcon.icns $(APP)/Contents/Resources/
	cp $(BIN) $(APP)/Contents/MacOS/tinylogi
	$(SIGN) $(APP)

# The icon is committed; this redraws it after editing macos/icon.swift.
icon:
	macos/icon.sh

# Notarizes the app and staples the ticket to it, so Gatekeeper accepts it even offline.
notarize: app
	rm -f target/notarize.zip
	ditto -c -k --keepParent $(APP) target/notarize.zip
	xcrun notarytool submit target/notarize.zip --keychain-profile $(NOTARY_PROFILE) --wait
	xcrun stapler staple $(APP)
	rm -f target/notarize.zip

# Release asset for the Homebrew cask: the notarized app plus its LaunchAgent and example config.
dist: notarize
	rm -rf target/dist $(ZIP)
	mkdir -p target/dist
	cp -R $(APP) macos/$(BUNDLE_ID).plist tinylogi.example.toml target/dist/
	ditto -c -k --norsrc --noextattr --noacl target/dist $(ZIP)
	shasum -a 256 $(ZIP)

# Tags the current commit as v$(VERSION) from Cargo.toml, publishes the zip as a GitHub release,
# then points the cask in $(TAP) at it. Bump the version in Cargo.toml and commit first.
release:
	@test -z "$$(git status --porcelain)" || { echo "release: commit your changes first"; exit 1; }
	@test -z "$$(git -C $(TAP) status --porcelain)" || { echo "release: $(TAP) has uncommitted changes"; exit 1; }
	@! git rev-parse -q --verify $(TAG) >/dev/null || { echo "release: $(TAG) exists, bump the version"; exit 1; }
	$(MAKE) dist
	git tag -a $(TAG) -m "tinylogi $(VERSION)"
	git push origin HEAD $(TAG)
	gh release create $(TAG) $(ZIP) --title "tinylogi $(VERSION)" --generate-notes
	git -C $(TAP) pull -q --ff-only
	sed -i '' -e 's/^  version ".*"/  version "$(VERSION)"/' \
		-e "s/^  sha256 \".*\"/  sha256 \"$$(shasum -a 256 $(ZIP) | cut -d' ' -f1)\"/" $(CASK)
	git -C $(TAP) commit -qam "tinylogi $(VERSION)"
	git -C $(TAP) push -q

# Runs the current build in the foreground with debug logging, pausing the installed app.
dev: app
	macos/dev.sh $(CURDIR)/$(APP)

# Follows the installed (Homebrew) app's log.
log:
	tail -f /tmp/tinylogi.log
