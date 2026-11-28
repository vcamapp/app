all: build test-ui-preview
build: test-package build-ui-preview

OPENRPC_SPEC = app/xcode/Sources/VCamRemoteControl/Resources/openrpc.json
OPENRPC_TEST_CLIENT = app/xcode/Tests/VCamRemoteControlTests/Generated

# Regenerate the public API code after editing openrpc.json.
# Install the generator: brew install tattn/openrpc/swift-openrpc-generator
# The app only serves the API, so the client goes to the tests, where it takes the models from the app's module.
generate-openrpc:
	swift-openrpc-generator $(OPENRPC_SPEC) -o app/xcode/Sources/VCamRemoteControl/Generated -n VCam -a package -c server
	swift-openrpc-generator $(OPENRPC_SPEC) -o .build/openrpc-client -n VCam -a package -c client
	mkdir -p $(OPENRPC_TEST_CLIENT)
	awk '{ print } /^import Foundation$$/ { print "import VCamRemoteControl" }' .build/openrpc-client/VCam.swift > $(OPENRPC_TEST_CLIENT)/VCam.swift

test-package:
	cd app/xcode && xcodebuild -scheme VCam-Package test -destination 'platform=macOS'

build-ui-preview:
	cd app/xcode/App && xcodebuild -project VCam.xcodeproj -scheme VCamUIPreview -derivedDataPath $(CURDIR)/.build/DerivedData/VCamUIPreview clean build

test-ui-preview:
	cd app/xcode/App && xcodebuild -project VCam.xcodeproj -scheme VCamUIPreviewUITests -derivedDataPath $(CURDIR)/.build/DerivedData/VCamUIPreview -resultBundlePath $(CURDIR)/.build/results/VCamUIPreviewUITests.xcresult test ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO CODE_SIGN_ENTITLEMENTS=""
