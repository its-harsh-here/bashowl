# Plan

The goal: every command gets the right answer, from `mv` to commands with `sudo` that can break a whole system. People can leave
bashowl on in every shell they use, including root's, and trust what it says.

Each section is a version. Inside it, the boxes are in the order to work on them: first what people use most or what does the most
damage. A box is ticked only after its check has been run and has passed, in the pull request that did the work. "You" is the person
who owns the project; those boxes can't be done by anyone else.
[docs/coverage.md](docs/coverage.md) lists every command with its kind and what works today.
[CONTRIBUTING.md](CONTRIBUTING.md) says when a command is finished.

## Dates

The target for 1.0 is 31 January 2027. The versions 0.2 to 0.9 are steps on the way and aren't released. The only release before 1.0 can
be a beta for Debian, under the conditions in the section "Debian 14".
The dates are estimates from 1 January 2027. Each column can be worked on next to the others:

| Days in January | The engine | Commands | Around them |
|---|---|---|---|
| 1 to 4 | 0.2 | | 0.3: the source package and the manual page |
| 5 to 7 | 0.6: `sudo` as a wrapper, root's shell | 0.4 | the rest of 0.3, until the 8th |
| 8 to 14 | 0.5 | 0.4 until the 11th, then 0.6 | 0.8: first the tldr-pages script, then the long tail |
| 15 to 17 | 0.7: git, and the key for network questions | 0.6 | 0.8 |
| 18 to 21 | 0.9: first the hook for AI tools | 0.6 | 0.8 |
| 22 to 25 | 0.9: zsh and fish | 0.7: the rest | 0.8 |
| 26 to 31 | 1.0: only fixes, no new commands | | |

- The engine column is one thread at a time, because everything in it changes the same code. Once each command has its own file, the
  other two can be split over as many threads as there are families of commands.
- zsh and fish come last. They are the first to move to 1.1 if time runs out.
- `sudo` as a wrapper and root's shell come early, because no command is finished before it works there.
- The long tail starts early, because more than 200 commands that change something are named in no other version.
- If a date slips, 1.0 comes later or has fewer commands. No check is loosened.

Debian 14 is a goal of its own, next to the versions. Its section comes after 0.3.

## In every version

- [ ] You: merge the pull requests.
  Check: main has them, and its checks on GitHub are green.

This box is never ticked for good. It comes back with each version.

## 0.1 Trust

- [x] The wrong previews listed in docs/coverage.md are fixed: `find` with something after `-delete`, `rm -d d/* d`, `chmod` on a
  folder and then a file in it, `sed -i` with the same file twice, and `rm -I`.
  Check: each has a test that fails without its fix, and the list in docs/coverage.md is empty.
- [x] The random tests make up what they never tried: options in any order, the same file twice, a folder together with what is in it.
  Check: with the fixes taken out, `make check-debian` finds the mistakes above by itself.
- [x] Deletions are compared with real runs on Debian 12, 13 and testing.
  Check: `make check-debian` passes three times in a row with new seeds. It includes commands that delete files.
- [x] There are test images with git and sudo for all three systems, made from a file in this repository.
  Check: the git previews are compared on Debian too, in the image that has git, and an ordinary user can run `sudo true` in the image.
- [x] The typing tests can also run inside a container.
  Check: `tests/live.py`, `tests/setups.py` and `tests/mirror.py 900 1` pass there on Debian 12, 13 and testing.
- [x] No difference in 20,000 random keys on each system. One turned up once on Debian 13, and 4,800 more keys did not bring it back.
  Check: `tests/mirror.py` presses 20,000 on each.
- [x] Everything also passes on Ubuntu 22.04, Ubuntu 24.04 and Fedora.
  Check: the same tests, in a container of each: `make check-others`, `make check-typing`, `tests/empty.py` and `tests/asks.py`.
- [x] It works next to bash-completion, fzf, starship and bash-preexec, loaded before or after them. With ble.sh it either works or
  stays out of the way.
  Check: a test for each, in both orders. `make check-beside` runs them on all six systems.
- [x] The warning "$x is empty here" works with `rm`.
  Check: a test with `rm -rf $x/`, inside a container.
- [x] `rm` says when it will ask about a read-only file.
  Check: a test compares it with what rm really asks, in a terminal.
- [x] GitHub runs all of this for every pull request, and the README shows the numbers for each system.
  Check: a pull request that breaks a deletion preview on purpose turns red.

## 0.2 Room for hundreds of commands, 1 to 4 January

- [x] Each command lives in its own file in `src/rules/`, which names its kind, the options it handles and its examples. The file is
  loaded only when that command is typed.
  Check: `make check` and `make check-debian` give the same previews as before for today's 13 commands, with the same seeds.
- [x] The examples in a rule are its tests.
  Check: `make check` runs them, and changing one expected line makes it fail.
- [x] One list holds all commands with kind and status: `src/commands.txt`. docs/coverage.md and the number in the README are made from it.
  Check: `make check` fails when either of them is out of date.
- [x] Silence means "this changes nothing". For a command that changes things and has no preview yet, one dim line says so, and
  also for a command that isn't in our list. For one that runs other code, one line says what would run.
  Check: in a real terminal, every command in docs/coverage.md that is not kind 4 shows a line, and so does one that isn't
  in it, such as `aws`. `ls`, `cat` and `grep` show none.
- [ ] It stays fast with many rules. Loading 1,000 rules up front cost 75 ms.
  Check: with 1,000 made-up rules, a preview takes under 20 ms and a new terminal opens less than 10 ms later.
- [ ] A script starts a new rule.
  Check: it makes a file that passes `make check` before anything is filled in, and answers "no preview".
- [ ] Someone who has never seen the code can add a command with only CONTRIBUTING.md.
  Check: add one that way, and fix every place where the page wasn't enough.

## 0.3 Easy to install, 1 to 8 January

- [ ] A tag on GitHub builds the packages for amd64 and arm64. It can also be started by hand, to try it before the first release.
  It is there, and both pass. What is missing is the number of the bug with the intent to package, as in the next box, and the first tag.
  Check: both install in a clean Debian 13, and `lintian` finds no errors or warnings.
- [ ] A proper Debian source package in `debian/`. It is there and passes `make check-package`. What is missing is the number of the
  bug with the intent to package: `lintian` warns until the changelog names it.
  Check: it builds from source in a clean Debian testing without network, `lintian` finds no errors or warnings, and its own test
  (autopkgtest) passes, so that Debian's machines can run it.
- [x] A manual page, and `bashowl help`.
  Check: `man bashowl` works after installing, and both name every setting and command that exists.
- [ ] Drafts of the two messages Debian needs, the intent to package and the request for a sponsor, in `docs/debian/`. Both are
  there; what is missing is two links in the request, which open only once the package is on mentors.debian.net.
  Check: they follow Debian's current templates, and every link in them opens.
- [ ] You: make the key that signs our apt repository, and keep it private.
  Check: only the public half is in this repository.
- [ ] Our own apt repository on GitHub Pages. It doesn't depend on Debian's dates.
  Check: in a clean Debian 12 and a clean Debian 13, the commands in the README install it, and `apt upgrade` brings a newer version.

## Debian 14, next to the versions

Debian takes no new packages into Debian 14 from 15 April 2027 on. Finding a sponsor, Debian's own check of every new package and the move
into testing all come before that, and nobody can promise how long they take. So the package is ready for a sponsor on 1 February. The source
package and the two drafts are boxes in 0.3. Correctness, security and reliability come before the date.

- [ ] The package meets what Debian asks of a new package, from its policy to the licence of every file.
  Check: a list in `docs/debian/` names each point and how it was checked, and nothing on it is open.
- [ ] You: release a beta for Debian on 1 February, but only if 1.0 isn't out by then and the beta is stable enough.
  Check: every check passes on all systems, docs/coverage.md lists no wrong preview, the outside review in 1.0 covers the code in the
  beta, and everything serious in it is fixed. The README says that it is a beta and what doesn't work yet.
- [ ] You: send the two messages to Debian, and work with the sponsor. The intent to package can go out as soon as its draft is
  ready. The request for a sponsor follows once the package can be downloaded.
  Check: the intent to package has a bug number, and the changelog closes it.
- [ ] You: decide by 1 March 2027 whether this version is good enough to freeze into Debian 14 for years.
  Check: the decision and its reason are one line in docs/decisions.md.
- [ ] The package is in Debian testing before 15 April 2027, if the decision was yes.
  Check: tracker.debian.org shows it in testing.
- [ ] If Debian 14 can't be reached, the same package goes on towards the release after it.
  Check: this section names the new dates, and the reason is one line in docs/decisions.md.

## 0.4 Everyday commands, 5 to 11 January

For each box, the check is the list "When a command is finished" in CONTRIBUTING.md, for every command it names. docs/coverage.md then
says "yes" for them.

- [ ] `rm`, `rmdir`, `unlink`, `shred`, `mv`, `cp`, `install`, `ln` with all options, among them `cp -u -b --parents`, `mv -u -b` and `ln -sf`.
  All options are done and compared with real runs. They also work behind `sudo` and its relatives. Open: root's shell, the third box of 0.6.
- [ ] `chmod`, `chown`, `chgrp`, `touch`, `mkdir`, `mktemp`, `mkfifo`, `mknod`, `truncate`. They have previews, and the random tests also
  run them with `sudo`, as another user and as root. What is missing is root's shell, the third box of 0.6.
- [ ] `tar`: unpacking with `--strip-components` and only some files, and making or adding to an archive. All of it has a preview or a reason
  why not. What is missing is root's shell, as above.
- [ ] `rsync`, with `--delete`, and `patch`.
- [ ] `find -delete` and `-fprint`, and `sed` with all options, among them `sed -f -z`. All options have a preview or a reason why not.
  What is missing is the sudo box in 0.6, as above, and `find -exec`, which is a box in 0.5.
- [ ] `unzip`, with `-o`, `zip`, and the compression tools: `gzip`, `bzip2`, `xz`, `zstd` and their other names. All of them have a preview or a
  reason why not. What is missing is the sudo box in 0.6, as above.
- [ ] `tee`, `dd`, `split`, `csplit`, `sort -o`, `uniq` and `shuf -o`. That completes coreutils.
- [ ] `crontab`, with `-r`.
- [ ] `curl` and `wget` writing to a file.
- [ ] Fewer than 8% of the random commands end in "no preview", with no wrong previews. Today it is about 13%.
  Check: `make check-debian` prints both numbers.

## 0.5 The language itself, 8 to 14 January

- [ ] Nothing the person types is ever run to find out.
  Check: a test puts a command that would leave a file behind into every place above, and no file appears.
- [ ] `bash -c '...'`, `xargs rm` and `find -exec rm` are looked into, and the command inside is previewed.
  `bash -c` is done, with the sudo box of 0.6.
  Check: the random tests wrap every command they know in each of these, without one wrong preview.
- [ ] In `mkdir new && mv a new`, the second part knows what the first would have done.
  Check: the random tests chain two to four commands that depend on each other, 1,000 on each system, without one wrong preview.
- [ ] Loops, `if`, `case`, `( )`, `{ }`, functions and here-documents are either previewed or declined with a reason that makes sense
  to a beginner.
  Check: the random tests make up lines with each of them, 1,000 on each system, without one wrong preview.

## 0.6 sudo and the system, 5 to 21 January

Commands here run for real only inside a throwaway container or virtual machine. Where that isn't possible, the check compares with the
tool's own simulation or with recorded output, and the pull request says which. Unless a box names its own check, it is the list
"When a command is finished" in CONTRIBUTING.md.

- [x] `sudo`, `doas`, `su -c`, `pkexec` and `run0` are wrappers. The command behind them is previewed with the rights it would have,
  including `sudo -u NAME` and `sudo bash -c '...'`.
  Check: the random tests put each wrapper before every command they know, in the image that has sudo. `make check-sudo` does that. `run0`
  needs systemd, so it has images of its own.
- [x] bashowl never runs sudo, not even `sudo -n`, and never asks for a password. When it can't see everything it says "at least".
  Check: a fake `sudo` that writes down every call stays empty through all tests, and a preview of a folder the person may not open says "at least".
- [ ] It can stay on in root's shell.
  Check: all tests pass as root too, inside a container.
- [ ] Root inside a container such as podman has fewer rights: it can't change files whose owner the container doesn't know, or give files to such a user.
  Previews with `sudo` may not know that yet; nobody has tested it.
  Check: real runs in podman without root, with files of such an owner.
- [ ] `apt`, `apt-get` and `dpkg`, among them `apt remove`. The answer comes from `apt-get -s`.
  Check: compared with what really gets installed and removed, in a container with a local package folder.
- [ ] `systemctl`, among them `systemctl stop`, and `service`: what is running, who uses it, what depends on it.
  Check: compared with real runs, in a container that runs systemd.
- [ ] Users and groups: `useradd`, `usermod`, `userdel`, `adduser`, `deluser`, `passwd`, the group commands.
- [ ] `kill`, `pkill`, `killall`, `fuser -k` with all options.
- [ ] `chown` and `chmod` on system folders, with a warning for what would stop working.
- [ ] `mount`, `umount`, `swapon`, `swapoff`: what is mounted and which programs use it.
- [ ] Disks: `mkfs`, `dd`, `fdisk`, `sfdisk`, `parted`, `wipefs`. Before anything else they show the disk's size, its partitions and
  what is mounted from it.
  Check: in a virtual machine with a spare disk, for every type in `mkfs`. Cloud sessions have no `/dev/kvm`, so first find out where it can run.
- [ ] Firewall: `nft`, `iptables`, `ufw`, with a warning when it would cut off the ssh connection in use.
- [ ] Cron and timers: `crontab -u`, and files in `/etc/cron.d`.
- [ ] Power: `reboot`, `poweroff`, `halt`, `shutdown`: who is logged in and what is still running.

## 0.7 Developer tools, 15 to 25 January

Unless a box names its own check, it is the list "When a command is finished" in CONTRIBUTING.md.

- [ ] Every git command that can lose work, among them `git push --force`, `git stash drop`, `git stash clear`, `git rebase` and
  `git checkout` of a branch.
  Check: compared with real runs in scratch repositories, 1,000 on each system.
- [ ] A question that needs the network is asked only after the person presses a key for it.
  Check: every other test runs in a container without network, and a test with a fake server counts no connection before that key.
- [ ] `docker` and `podman`: `rm`, `rmi`, `volume rm`, `system prune`, `compose down -v`.
- [ ] `pip`, `npm` and `cargo`: what would be removed or replaced, and that installing runs other people's code.
- [ ] Databases: `dropdb`, and statements written on the command line for `psql`, `mysql`, `sqlite3` and `redis-cli`.

## 0.8 The long tail, 8 to 25 January

Counted on 1 January 2027: tldr-pages has about 31,000 examples for common and Linux commands. About 26,000 of them are for commands
that docs/coverage.md doesn't list, such as `aws` and `kubectl`. Those don't count for the 95% here and the 98% in 1.0. They show the
line from 0.2 that there is no preview. A command that is added to the list counts from then on, and none is taken off to raise the number.

- [ ] The examples of the tldr-pages project for common and Linux commands are test lines, only as test data and with credit.
  Check: a script measures how many get the right answer, how many are declined and how many are wrong. Of the
  examples for commands in docs/coverage.md, 95% are right.
- [ ] Every command of a standard Debian install has a kind and gets the right answer. A minimal Debian 13 alone has about 340.
  Check: no "no" or "partly" is left in the first table of docs/coverage.md.

## 0.9 More places, 18 to 25 January

- [ ] AI coding tools can ask for a preview before they run a command. Claude Code first, as a hook that calls `bashowl explain`.
  Check: a test sends the hook what the tool would send, and gets the same preview as in bash.
- [ ] zsh.
  Check: the typing tests pass in zsh.
- [ ] fish.
  Check: the typing tests pass in fish.

## 1.0 Ready for everyone, 26 to 31 January

- [ ] You: make the release on GitHub, once everything below is ticked. Claude Code can't push tags from the browser.
  Check: the release page shows 1.0, and its changes match CHANGELOG.md.
- [ ] You: find someone outside the project for a security review, by 10 January. They can start on the 11th, and their report is needed
  by the 25th, because the beta for Debian needs it too. What changes in the engine after that, they read before the release.
  Check: their report is linked in the README, and everything serious in it is fixed.
- [ ] The rule format stays the same from here on.
  Check: it is described in one page, and a test loads the rules of version 1.0 in every later version.
- [ ] No wrong preview in 100,000 random runs over all systems.
  Check: the numbers and seeds are in the README.
- [ ] 98% of the tldr-pages examples for commands in docs/coverage.md are right.
  Check: the script from 0.8.
