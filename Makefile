.PHONY: setup install check format test helper app app-test

setup:
	bun install

# A wrapper, not a compiled binary: mml open bundles the viewer from source at start-up.
install: setup
	@mkdir -p $(HOME)/.local/bin
	@printf '#!/bin/sh\nexec bun "%s/apps/cli/src/index.ts" "$$@"\n' "$(CURDIR)" > $(HOME)/.local/bin/mml
	@chmod +x $(HOME)/.local/bin/mml
	@echo "mml -> $(HOME)/.local/bin/mml (runs this checkout)"
	@case ":$$PATH:" in *":$(HOME)/.local/bin:"*) ;; *) \
		echo "~/.local/bin is not on your PATH yet. Run this, then open a new terminal:"; \
		echo "  echo 'export PATH=\"\$$HOME/.local/bin:\$$PATH\"' >> ~/.zshrc" ;; esac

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
