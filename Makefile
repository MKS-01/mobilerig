.PHONY: setup check format test helper helper-test app app-test latency

setup:
	cd server && bun install

check:
	cd server && bun run check

format:
	cd server && bun run format

test:
	cd server && bun test

helper:
	cd native/mml-helper && swift build -c release

helper-test:
	cd native/mml-helper && swift test

# How long the rig takes to show a touch; boots an emulator there if none runs.
RIG ?= rig-alpha
latency:
	@mkdir -p .mml && swiftc -O -o .mml/latency scripts/latency.swift && .mml/latency $(RIG) $(DEVICE)

# The native Mac app: apps/mac/dist/mac-mobile-lab.app, signed ad hoc.
app:
	apps/mac/build-app.sh

# Runs mmld on loopback for the link tests, so it needs `make setup` first.
app-test:
	cd apps/mac && swift test
