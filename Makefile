# W820NB Plus Settings: macOS menu bar app for the Edifier W820NB Plus
#
#   make          build the app into build/W820NB Plus Settings.app
#   make run      build and open it
#   make test     run the unit tests
#   make install  copy the app to /Applications
#   make release  build the zip for a GitHub release into build/release
#   make icon     redraw Support/Icon/AppIcon.icns from AppIcon.svg
#   make clean

APP := build/W820NB Plus Settings.app
# Universal: one build that runs on Apple silicon and Intel Macs
ARCHS := --arch arm64 --arch x86_64
BIN := .build/apple/Products/Release
VERSION := $(shell sed -n 's/.*current = "\(.*\)"/\1/p' Sources/W820NBPlusKit/Version.swift)
RELEASE := build/release

.PHONY: app run test install release icon clean

app:
	swift build -c release $(ARCHS)
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS"
	mkdir -p "$(APP)/Contents/Resources"
	cp Support/Info.plist "$(APP)/Contents/Info.plist"
	cp Support/Icon/AppIcon.icns "$(APP)/Contents/Resources/AppIcon.icns"
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(APP)/Contents/Info.plist"
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(VERSION)" "$(APP)/Contents/Info.plist"
	cp $(BIN)/W820NBPlus "$(APP)/Contents/MacOS/W820NBPlus"
	codesign --force --sign - "$(APP)"

run: app
	open "$(APP)"

test:
	swift test

install: app
	rm -rf "/Applications/W820NB Plus Settings.app"
	cp -R "$(APP)" /Applications/

# Unsigned build: macOS asks the user to allow the app on first open
release: test app
	mkdir -p $(RELEASE)
	ditto -c -k --norsrc --noextattr --keepParent "$(APP)" "$(RELEASE)/W820NB-Plus-Settings-$(VERSION).zip"
	cd $(RELEASE) && shasum -a 256 *-$(VERSION).zip > checksums.txt
	cat $(RELEASE)/checksums.txt

ICONSET := build/AppIcon.iconset

icon:
	mkdir -p $(ICONSET)
	for size in 16 32 128 256 512; do \
		swift Support/Icon/render.swift Support/Icon/AppIcon.svg $(ICONSET)/icon_$${size}x$${size}.png $$size; \
		swift Support/Icon/render.swift Support/Icon/AppIcon.svg $(ICONSET)/icon_$${size}x$${size}@2x.png $$((size * 2)); \
	done
	iconutil --convert icns --output Support/Icon/AppIcon.icns $(ICONSET)

clean:
	rm -rf .build build
