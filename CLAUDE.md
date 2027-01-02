# bashowl

Shows what a command will do while someone types it in bash. A wrong preview is worse than none.

The goal is the right answer for every command, including those with `sudo`, so that people can leave it on in every shell, root's too.
PLAN.md has the versions and their boxes, src/commands.txt every command with its kind and status (docs/coverage.md shows it), CONTRIBUTING.md the five kinds
and when a command is finished, and docs/decisions.md the choices already made.

## Commands

- Build: `make` (needs only gcc)
- Quick check, about 15 seconds: `make check`
- All checks in Debian containers, with commands that delete files: `make check-debian` (needs podman or docker)
- The same on Ubuntu 22.04, Ubuntu 24.04 and Fedora: `make check-others`
- Behind sudo, doas, su, pkexec, run0 and `bash -c`, on every system: `make -j2 -O check-sudo` (needs podman or docker)
- All of it in root's own shell, in containers: `make -j3 -O check-root` (needs podman or docker)
- Typing in a real terminal: `python3 tests/live.py`, `python3 tests/setups.py`, `python3 tests/mirror.py 900 1` (need pyte: `sudo apt install python3-pyte`)
- The same three inside containers of all six systems, 6 minutes: `make -j9 -O check-typing` (needs podman or docker, but not pyte)
- Next to bash-completion, fzf, starship, bash-preexec and ble.sh, in the same containers, 5 minutes: `make -j2 -O check-beside`. With random keys:
  `python3 tests/mirror.py 900 1 --beside "fzf, before" --image bashowl-test:13` (the names are in `TOOLS` in tests/live.py)
- The Debian package, built, checked and tested in clean containers, 64 and 32 bits, a minute: `make check-package` (needs podman or docker)
- Empty variables and `rm`, in containers: `python3 tests/empty.py` (needs pyte, and podman or docker)
- What `rm` asks about read-only files, in containers: `python3 tests/asks.py` (the same needs)
- Files whose owner a container doesn't know: `python3 tests/strangers.py 13 fedora` (needs podman, as an ordinary user)
- Folders where a disk is attached, in containers: `python3 tests/mounts.py 12 13 testing` (needs podman or docker)
- A folder with 100,000 files: `python3 tests/many.py` (part of `make check`)
- Only some commands, while working on them: `python3 tests/truth.py 1000 --only mv,cp --made-up --image bashowl-test:13 --removals`
- The page's demo against the real tool: `node tests/demo.mjs`
- After a change in src/commands.txt: `make lists` writes the tables in docs/coverage.md and the numbers in README.md
- One preview as text: `make && bash --norc -c 'enable -f src/bashowl.so bashowl; bashowl on src/engine.bash; bashowl explain "mv a b"'`
- Whether every command that isn't harmless shows a line: `python3 tests/lines.py` (part of `make check`), and typed: `python3 tests/lines.py --typed`
- What the rules say about their options: `python3 tests/rules.py rm mv` (part of `make check`). Each command is one file in src/rules/.
- The one-file version: `make try` writes docs/try-bashowl.sh. Rebuild it after every change in src/.

## How a change gets in

- Take one box of PLAN.md, or one small family of commands. New branch from main, small commits, one pull request.
- Run every check above on the final code: `make check` three times, the others once. Put what they printed in the pull request, and
  tick the box there.
- Every bug you find gets a test that fails without its fix.
- When a command gets better or worse, change its line in src/commands.txt and run `make lists`. Write each choice in one line in docs/decisions.md.
- README, CHANGELOG and the web page say only what is true now, including what doesn't work yet.
- Push only your own branch. A person merges, tags and releases.

## In a cloud session

- Docker is there but not running. Start it with `dockerd > /tmp/dockerd.log 2>&1 &`.
- The typing tests need pyte: `pip install --break-system-packages pyte`.
- The test images need deb.debian.org, archive.ubuntu.com, security.ubuntu.com and dl.fedoraproject.org, which the network settings must allow.
  If they do, first run `sh tools/cloud-debian.sh debian:12 debian:13 debian:testing ubuntu:22.04 ubuntu:24.04 fedora i386/debian:testing`, so that apt and dnf in a
  build get through the session's proxy.
- If they don't, use, for Debian, images from Docker Hub that have git but no sudo: `buildpack-deps:bookworm-scm`, `trixie-scm` and `forky-scm` (testing).
- Everything starts as root. `tests/truth.py`, and the typing tests with `--image`, step down to an ordinary user by themselves.

## Rules

- Never run what the user is typing, and never expand anything that could run code.
- When unsure, set `why` and stop. Never guess, and never show nothing when something went wrong.
- Silence must mean "this changes nothing". A rule that can't tell calls `_owl_blind` with one sentence, or sets `why`. It never just returns.
- Never run sudo, not even `sudo -n`. Never ask for a password or read with more rights than the person has. Say "at least" when you
  can't see everything.
- Ask another tool only if its manual promises that nothing changes, it needs no root and no network, it runs no code from the folder,
  and it answers in time. `apt-get -s` qualifies, `make -n` doesn't.
- Test commands that delete files or need root only inside a throwaway container or virtual machine, for example with
  `tests/truth.py --image`. Never on this computer.
- Never loosen a test to make it pass. Fix the preview, or decline it with a clear reason.
- Test the plugin the way people load it: from the startup file, in a real terminal. Loading it at the prompt hides bugs.
- No paid services, no telemetry, nothing extra for users to install. No network use, unless the person presses a key for it.
- Text on screen is plain English: short, lower case, no jargon.

## Traps we already fell into

- readline: if `rl_redisplay_function` is set while readline starts, or when TERM changes, it never learns what the terminal can do. Ctrl-L and long lines break. So the hook is in place only while waiting for a key.
- bash points `prompt_string_pointer` at PS2 right after it prints PS1. Compare `current_prompt_string` with `ps1_prompt` instead.
- Ctrl-C: drop our rows, call `rl_check_signals()`, then `rl_signal_event_hook`, which jumps to a new prompt. In any other order the shell hangs or the rows come back.
- A resized window: hand drawing back to readline for that moment, or it prints the line twice.
- A long line can wrap onto our rows. readline doesn't know they are there, so we clear them.
- `<( ... )` is read again when it runs, so an alias such as `find=fd` leaks in unless aliases are off in the copy.
- `[[ -w $file ]]` asks about the person at the keyboard. Behind `sudo -u NAME` that is the wrong one: use `_owl_may`, and `_owl_owns` for `-O`.
- A bash array is slow when it is read back and forth: `r[i+1]` in the condition of a loop over `r[k]` made 5,000 names take a tenth of a second.
- Names inside the engine can hide the user's own. Declare every one `local`, and expand words only with `bashowl expand`, which uses the user's names.
- bash collects every finished child by itself. When we wait for one, block SIGCHLD first, or on a busy computer bash is sometimes quicker and we report a failure that never happened.
- A key such as Alt-C can run a command (`bind -x`), which prints from the line on. Our rows must be gone by then, or the end of a row stays behind the command and reads as part of it. Such a key arrives as several bytes, and only `rl_readline_state` tells that we are inside one.
- ble.sh replaces readline, which then never sees the line. `_ble_attached` says so, also after `ble-detach`.
- The copy of the shell must drop all traps. Tools such as bash-preexec use a DEBUG trap and would record commands nobody ran.
- Test as an ordinary user, not as root. Root never meets a permission problem, and that hid real mistakes: `chmod -R 600 folder` locks its owner out halfway, `cp` can't replace a read-only file but `mv` can, and `sudo` does not cover a `>`.
- Whatever `src/bashowl.bash` leaves in the shell shows up when the person presses Tab. Our 38 functions did, so the engine is loaded only in the copy.
- A small system may lack a tool the engine asks. Without `diff`, as in Fedora's container image, `sed -i` seemed to change nothing.
- `mv a b` renames before it checks its options together, so `mv -n -b a new` ends with an error and has moved the file all the same.
- What a version number promises can be wrong: Ubuntu 24.04's coreutils 9.4 knows `--update=none-fail`, which came with 9.5. Ask `--help` for the option, as `_owl_offers` does.
- `zip -sf` only shows what zip would do, its manual says. With `-m` it deletes the files all the same. Run a tool under `strace` with each option before the engine asks it.
- git's messages are translated. Read them with LC_ALL=C.
- `history_tokenize` splits `&>>` into `&>` and `>`.
- `sscanf` and `strtol`, compiled on a new system, need its C library. The plugin then doesn't load on Debian 12, and neither does the ready-made one in docs/try-bashowl.sh.
- history_tokenize drops line breaks between words, so two pasted lines look like one. And it cuts the last bracket off `$((1+2))`.
- In `[[ $w == $x ]]`, a pattern `a|b` in `$x` works only as `@($x)`, and `case` knows such patterns only with extglob on.
- An option whose value is optional, such as `journalctl -n`, doesn't take the next word with it. `journalctl -n --rotate` does rotate.
- The random tests find only what they make up. They passed for `find . -name x -delete` while `find . -delete -name x` was wrong.
  When you add a command, build it from `options()`, `names()` and `mix()` in tests/truth.py: they give options in any order, the same
  file twice and a folder with what is in it. The first run with them found 34 wrong previews in 881.
