# NonGrata Dashboard. `make check` must stay green before every commit.
.PHONY: check public vectors sync-vectors test generate build build-ios build-macos archive archive-ios archive-macos signing icon clean

PROJECT := App/NonGrataDashboard.xcodeproj
SCHEME := NonGrataDashboard
DERIVED := build/DerivedData
ARCHIVES := build/Archives
EXPORT := build/Export

# Without your Team ID (App/Config/Local.xcconfig, git ignores it) the app is built unsigned.
ifeq ($(wildcard App/Config/Local.xcconfig),)
SIGNING := CODE_SIGNING_ALLOWED=NO
else
SIGNING := -allowProvisioningUpdates
endif

XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) -quiet $(SIGNING)

check: public vectors test build

# No private term (from the local, git-ignored .public-terms) in any file git would commit.
public:
	@scripts/check-public.sh

# The signature vectors must be identical to NonGrata's spec/device-signature-vectors.json.
vectors:
	@scripts/check-vectors.sh

sync-vectors:
	@scripts/check-vectors.sh --sync

test:
	cd Packages/NonGrataAdminKit && swift test

generate:
	cd App && xcodegen generate --quiet

build: build-ios build-macos

build-ios: generate
	$(XCODEBUILD) -destination 'generic/platform=iOS Simulator' build
	@echo "Built for the iOS Simulator."

build-macos: generate
	$(XCODEBUILD) -destination 'generic/platform=macOS' build
	@echo "Built for macOS."

# Signed Release archives, exported as the packages App Store Connect takes: an .ipa in
# $(EXPORT)/iOS and a .pkg in $(EXPORT)/macOS. Nothing is uploaded. Needs Local.xcconfig and
# your Apple account in Xcode. `make archive BUILD=2` sets the build number.
EXPORT_ARCHIVE := xcodebuild -exportArchive -exportOptionsPlist App/Config/ExportOptions.plist -allowProvisioningUpdates -quiet
BUILD_NUMBER := $(if $(BUILD),CURRENT_PROJECT_VERSION=$(BUILD))

archive: archive-ios archive-macos

signing:
	@test -f App/Config/Local.xcconfig || { echo "An archive is signed: fill in App/Config/Local.xcconfig first (see the README)." >&2; exit 1; }

archive-ios: signing generate
	$(XCODEBUILD) -destination 'generic/platform=iOS' -archivePath $(ARCHIVES)/NonGrataDashboard-iOS.xcarchive $(BUILD_NUMBER) archive
	$(EXPORT_ARCHIVE) -archivePath $(ARCHIVES)/NonGrataDashboard-iOS.xcarchive -exportPath $(EXPORT)/iOS
	@echo "Exported $(EXPORT)/iOS."

archive-macos: signing generate
	$(XCODEBUILD) -destination 'generic/platform=macOS' -archivePath $(ARCHIVES)/NonGrataDashboard-macOS.xcarchive $(BUILD_NUMBER) archive
	$(EXPORT_ARCHIVE) -archivePath $(ARCHIVES)/NonGrataDashboard-macOS.xcarchive -exportPath $(EXPORT)/macOS
	@echo "Exported $(EXPORT)/macOS."

# Re-renders the app icon PNGs from App/Icon/AppIcon.svg (needs rsvg-convert).
icon:
	scripts/render-icon.sh

clean:
	rm -rf build Packages/NonGrataAdminKit/.build $(PROJECT)
