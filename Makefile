# make            build the plugin (needs only gcc; no bash headers)
# make check      compare the examples in the rules with their previews, ask in a folder with 100,000 files, ask for one with every option the rules list, look whether every command that is not harmless shows a line, compare 1,000 previews with what the commands really do, in scratch folders under /tmp, and check the help texts and the lists
# make lists     write the tables in docs/coverage.md and the numbers in the README from src/commands.txt
# make check-debian   the same inside Debian 12, 13 and testing with git and sudo, and with commands that delete files (podman or docker)
# make check-others   the same inside Ubuntu 22.04, Ubuntu 24.04 and Fedora
# make check-sudo     random commands behind sudo, doas, su, pkexec and bash -c on all six systems, and behind run0 on the three that have it (add -j2 -O)
# make check-root     the random commands and the typing in root's shell, in containers of all six systems (add -j3 -O)
# make check-typing   type into a real bash inside all six systems (add -j9 -O to run nine at once: 6 minutes)
# make check-beside   type next to bash-completion, fzf, starship, bash-preexec and ble.sh inside the same six (add -j2 -O: 5 minutes)
# make try        build docs/try-bashowl.sh, the one file people can try without installing
# make install    install under /usr/local (change with PREFIX=)
# make deb        build a Debian package for this machine (needs debhelper)
# make check-package  build the Debian source package in a clean Debian testing, check it with lintian and run its own tests (podman or docker)
PREFIX  ?= /usr/local
CFLAGS  ?= -O2 -g0 -fstack-protector-strong -D_FORTIFY_SOURCE=2

all: src/bashowl.so

src/bashowl.so: src/bashowl.c
	$(CC) -std=gnu99 -Wall -Wextra $(CPPFLAGS) $(CFLAGS) $(LDFLAGS) -fPIC -shared -o $@ $<

lists:
	python3 tools/lists.py

check: all
	python3 tools/lists.py --check
	python3 tests/help.py
	python3 tests/rules.py
	python3 tests/many.py
	python3 tests/lines.py
	python3 tests/truth.py 1000

DEBIAN := 12 13 testing
OTHERS := ubuntu-22.04 ubuntu-24.04 fedora

check-debian: SYSTEMS = $(DEBIAN)
check-others: SYSTEMS = $(OTHERS)
check-debian check-others: all
	for v in $(SYSTEMS); do python3 tests/truth.py 1000 --image bashowl-test:$$v --removals || exit 1; done

SUDO := $(foreach v,$(DEBIAN) $(OTHERS) 13-run0 testing-run0 fedora-run0,sudo.$v)
check-sudo: $(SUDO)
$(SUDO): all
	python3 tests/truth.py 1000 --image bashowl-test:$(patsubst sudo.%,%,$@) --made-up --wrapped --removals

ROOT := $(foreach v,$(DEBIAN) $(OTHERS),root.$v)
check-root: $(ROOT)
$(ROOT): SYSTEM = bashowl-test:$(patsubst root.%,%,$@)
$(ROOT): all
	python3 tests/truth.py 1000 --image $(SYSTEM) --root --removals
	python3 tests/live.py --image $(SYSTEM) --root
	python3 tests/setups.py --image $(SYSTEM) --root
	python3 tests/mirror.py 900 1 --image $(SYSTEM) --root

TYPING := $(foreach v,$(DEBIAN) $(OTHERS),live.$v setups.$v mirror.$v lines.$v)
check-typing: $(TYPING)
$(TYPING): all
	python3 tests/$(firstword $(subst ., ,$@)).py $(if $(filter mirror.%,$@),900 1)$(if $(filter lines.%,$@),--typed) --image bashowl-test:$(patsubst $(firstword $(subst ., ,$@)).%,%,$@)

BESIDE := $(foreach v,$(DEBIAN) $(OTHERS),beside.$v)
check-beside: $(BESIDE)
$(BESIDE): all
	python3 tests/beside.py --image bashowl-test:$(patsubst beside.%,%,$@)

try: docs/try-bashowl.sh

docs/try-bashowl.sh: src/try.sh src/bashowl.c src/engine.bash src/commands.txt $(wildcard src/rules/*.bash) src/bashowl.bash src/bashowl.so tools/pack.sh
	sh tools/pack.sh > $@.new && bash -n $@.new && mv $@.new $@

install: all
	install -Dm644 src/bashowl.so    $(DESTDIR)$(PREFIX)/lib/bashowl/bashowl.so
	install -Dm644 src/engine.bash      $(DESTDIR)$(PREFIX)/share/bashowl/engine.bash
	install -Dm644 src/commands.txt     $(DESTDIR)$(PREFIX)/share/bashowl/commands.txt
	install -d $(DESTDIR)$(PREFIX)/share/bashowl/rules
	install -m644 src/rules/*.bash   $(DESTDIR)$(PREFIX)/share/bashowl/rules
	install -Dm644 src/bashowl.bash  $(DESTDIR)$(PREFIX)/share/bashowl/bashowl.bash
	install -Dm755 src/bashowl.sh    $(DESTDIR)$(PREFIX)/bin/bashowl
	install -Dm644 src/bashowl.1     $(DESTDIR)$(PREFIX)/share/man/man1/bashowl.1
	sed -i "s/@COMMANDS@/$$(echo $(sort $(basename $(notdir $(wildcard src/rules/*.bash)))) | sed 's/ /, /g')/" $(DESTDIR)$(PREFIX)/share/man/man1/bashowl.1
	sed -i 's|/usr/share|$(PREFIX)/share|g; s|/usr/lib|$(PREFIX)/lib|g' $(DESTDIR)$(PREFIX)/share/bashowl/bashowl.bash $(DESTDIR)$(PREFIX)/bin/bashowl $(DESTDIR)$(PREFIX)/share/man/man1/bashowl.1

# Built from a copy, because dpkg-buildpackage writes next to the folder it builds.
deb:
	rm -rf build/deb && mkdir -p build/deb/bashowl
	tar -c --exclude=./build --exclude=./.git . | tar -xC build/deb/bashowl
	cd build/deb/bashowl && dpkg-buildpackage --build=binary --no-sign
	mv build/deb/bashowl_*.deb build/

# On 32 bits too, because Debian still has such systems.
PACKAGE := package.amd64 package.i386
check-package: $(PACKAGE)
$(PACKAGE):
	python3 tests/package.py $(patsubst package.%,%,$@)

.PHONY: all lists check check-debian check-others check-sudo $(SUDO) check-root $(ROOT) check-typing $(TYPING) check-beside $(BESIDE) try install deb check-package $(PACKAGE)
