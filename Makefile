.PHONY: check test app app-test phone-test latency

# The rig server builds with its tests, then the repo is scanned for personal details.
check:
	cd server && swift build --build-tests
	scripts/check-private.sh

test:
	cd server && swift test

# The tests of the real iPhone's stream, in the helper only your Mac runs.
phone-test:
	cd native/mml-iphone && swift test

# How long the rig takes to show a touch; boots an emulator there if none runs.
RIG ?= rig-alpha
latency:
	@mkdir -p .mml && swiftc -O -o .mml/latency scripts/latency.swift && .mml/latency $(RIG) $(DEVICE)

# The native Mac app: apps/mac/dist/mac-mobile-lab.app, signed ad hoc.
app:
	apps/mac/build-app.sh

# The link tests run the real server on loopback, so it is built first.
app-test:
	cd server && swift build --product mmld
	cd apps/mac && swift test
