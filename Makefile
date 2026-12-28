.PHONY: check test app app-test tools-test phone-test android-test latency

# The rig server and what it shares with the app build with their tests, then the repo is scanned for personal details.
check:
	cd shared && swift build --build-tests
	cd server && swift build --build-tests
	scripts/check-private.sh

test:
	cd shared && swift test
	cd server && swift test

# The tests of the real iPhone's stream, in the helper only your Mac runs.
phone-test:
	cd native/mobilerig-iphone && swift test

# The Ports and Storage pages' logic alone, which app-test runs too.
tools-test:
	cd apps/mac && swift test --filter MobileRigToolsTests

# The tests of the program on an Android phone: who may connect, bad messages, a slow link. No phone needed.
android-test:
	native/mobilerig-android/build.sh test

# How long the rig takes to show a touch; boots an emulator there if none runs.
RIG ?= rig-alpha
latency:
	@mkdir -p .mobilerig && swiftc -O -o .mobilerig/latency scripts/latency.swift && .mobilerig/latency $(RIG) $(DEVICE)

# The native Mac app: apps/mac/dist/MobileRig.app, signed ad hoc.
app:
	apps/mac/build-app.sh

# The link tests run the real server on loopback, so it is built first.
app-test:
	cd server && swift build --product mobilerigd
	cd apps/mac && swift test
