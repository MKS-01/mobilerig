.PHONY: setup check format test helper app app-test

setup:
	bun install

check:
	bun run check

format:
	bun run format

test:
	bun test

helper:
	cd native/mml-helper && swift build

# The native Mac app: apps/mac/dist/mac-mobile-lab.app, signed ad hoc.
app:
	apps/mac/build-app.sh

# Runs mmld on loopback for the link tests, so it needs `make setup` first.
app-test:
	cd apps/mac && swift test
