# Command Line Tools ship the Swift Testing macros outside the default plugin path.
TESTING_PLUGINS := $(wildcard /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing)
SWIFT_TEST_FLAGS := $(if $(TESTING_PLUGINS),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS),)

.PHONY: app dmg run dev test check-strings clean

# Build build/amusic.app (app + helper).
app:
	scripts/build-app.sh

# Build build/amusic-<version>.dmg. Ad-hoc signed unless SIGN_ID is set;
# NOTARY_PROFILE also notarizes it. See scripts/make-dmg.sh.
dmg:
	scripts/make-dmg.sh

# Build and open the app.
run: app
	open build/amusic.app

# Run unbundled from source (helper found in helpers/amusic-dl/bin).
dev:
	$(MAKE) -C helpers/amusic-dl build
	cd app && swift run amusic

test: check-strings
	$(MAKE) -C helpers/amusic-dl test
	cd app && swift test $(SWIFT_TEST_FLAGS)

# Every L("…") key has a Vietnamese translation with matching %@/%lld.
check-strings:
	python3 scripts/check-strings.py

clean:
	rm -rf build app/.build
	$(MAKE) -C helpers/amusic-dl clean
