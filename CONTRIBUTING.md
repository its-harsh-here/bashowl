# Help build bashowl

You need Linux, `gcc`, `make`, `python3`, and the tools whose examples are compared: `zip`, `unzip`, `bzip2`, `xz` and `zstd`. Build it and check that everything works:

```
make
make check
```

`make check` makes up 1,000 random commands, asks for each preview, really runs the command in a scratch folder under
`/tmp`, and compares. It takes about 15 seconds and never deletes anything. First it compares the examples
in the rules with what bashowl shows, looks whether every command that isn't harmless shows a line, asks for a preview with every option the rules list, and checks that the lists are
up to date and that `bashowl help` and the manual page, `src/bashowl.1`, name every setting and command. The list of commands with a preview gets into both by itself.

## The five kinds of commands

A command is supported when bashowl gives the right answer for its kind, for every option in its manual page.

| Kind | Examples | The right answer |
|---|---|---|
| 1. Changes things, and reading shows what | `rm`, `mv`, `ln`, `mkfs` | exactly what will change |
| 2. Can be asked to simulate | `apt-get -s` | what the tool says would change |
| 3. Can be looked up | `systemctl stop`, `kill`, `umount` | what is running, who uses it, what depends on it |
| 4. Only reads | `ls`, `cat`, `grep` | nothing at all |
| 5. Runs other code | `./install.sh`, `python app.py`, `ssh` | one line that says what would run; for `bash -c 'rm x'`, what is inside |

Kind 2 has conditions: the manual promises that nothing changes, it needs no root and no network, it runs no code from the folder, and
it answers in time. `make -n` fails them, because it can still run parts of the Makefile.

[docs/coverage.md](docs/coverage.md) lists every command with its kind and what works today. Pick one that says "no" or "partly". The
ones people use most, or that do the most damage, come first. [PLAN.md](PLAN.md) has the order.

## Add a command

This is the best way to start. Every command has its own file in `src/rules/`, and nothing else has to know about it: bashowl finds it by its name. It is
read only when somebody types that command. Here is how `tee` was added:

1. **Make the file** `src/rules/tee.bash`. Its top says what the rule can do:

   ```
   # tee: writes what it reads into files
   # kind: 1
   # options: -a, -i, -p, --append, --ignore-interrupts
   # declined: --output-error, --output-error=warn
   # folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old
   # examples:
   #   $ echo hi | tee a.log
   #   overwrites 1 file (10 B): a.log
   #   $ echo hi | tee /dev/null
   ```

   `options` get a preview, and `declined` ones a "no preview" with a reason (`none` when there are none). An option that needs a word after it comes with one, as in
   `-C old`. A long list goes on in the next line, with four more spaces. `folder` makes the sample folder for the examples. Under each
   example stand the rows it shows, or nothing when it shows nothing.

   The examples are tests. `make check` asks for a preview of each, in a fresh sample folder and as an ordinary user, and fails when a row
   differs. Only the order of the names in a row may, because the disk decides it. Then it puts every option into the first example and looks whether the
   file is right about it. `python3 tests/rules.py tee` does all this for one command, in a second.
   `make check-debian` also runs the examples of kind 1 for real, in a container, and compares. It doesn't run those with `sudo` or its relatives, `~`, `..`, a `$name` or a
   path that starts with `/`, or those that make something in /tmp. Make sure something really changes: a file that is replaced by the same text counts as not changed.

2. **Write the function** `_owl_tee` below that. In its name, `_` stands for everything that isn't a letter or digit: `_owl_apt_get`. It gets the words after the command name, and it fills lists:

   | List | Meaning | On screen |
   |---|---|---|
   | `del` | files that would go | deletes ... |
   | `over` | files that would be replaced | overwrites ... |
   | `make` | files that would appear | creates ... |
   | `chg` | files that would change, with `what` saying how | changes ... |
   | `moved` | pairs: from, to | moves ... to ... |
   | `back` | pairs: a file, the name its old version gets | keeps the old ... as ... |
   | `warn`, `note` | sentences: important, less important | as written |
   | `why` | you can't be sure | no preview: ... |

   Start with `_owl_words "$@" && _owl_only LETTERS LONG-OPTIONS || return`. The first part turns the words into names, the
   way bash would. The second part stops with "not covered yet" when it meets an option you don't handle.
   When an option takes a word with it, as `-m 700` does, use `_owl_all "$@" && _owl_options LETTERS LONG-OPTIONS "${reply[@]}"` instead; `mkdir` shows how.
   When you want the long names, and options take values, as in `-t old` or `--suffix=.x`, use `_owl_getopt 't:/target-directory: S:/suffix: f/force' "$@" || return`
   instead, as `mv` does. It reads them as the command itself does, also shortened or written together, and `flags` then holds the long names.
   For a command that would end with an error, call `_owl_fails "why it fails"`. It is called without words too, which mostly is an error.
   Declare every variable `local`. To use a function from another rule, call `_owl_load` with its name first, as `cp` does with `mv`.

   Permissions are checked for you afterwards, in `_owl_allowed` in `src/engine.bash`. If your command puts a new file in the place of an
   old one, as `mv` does, instead of writing into it, set `needs=folder`, or `swap[path]=1` for just that file, and if only the owner of a file may do it, as with `shred`, `needs=owner`. When your function has checked by itself that every file in `chg` may be changed, as `chmod` does, set `needs=checked`. For more, add a function `_owl_tee_allowed`; `rm` has one.

   Ask about rights with `_owl_may w "$file"` (also `r` and `x`) and about the owner with `_owl_owns "$file"`, and not with `[[ -w $file ]]` or `[[ -O $file ]]`:
   those ask about the person at the keyboard, and behind `sudo -u NAME` somebody else runs the command. `me` is that user's number, 0 for root.
   When a new file's permissions matter, `_owl_umask` fills `mask`. `tests/rules.py` fails when a rule forgets this.

   When the command does something you can't preview, call `_owl_blind "no preview for tee with that yet"`. Returning without a word says
   "this changes nothing", so do that only when it is true.

3. **Teach the test** to make up such commands: add a part to `one_cmd()` in `tests/truth.py`. `options()` picks options, `names()` picks files,
   often the same one twice or a folder with what is in it, and `mix()` puts them in any order. Include the odd cases: files that
   aren't there, folders, names with spaces, variables, wildcards. When you fix a wrong preview, add its command to `KNOWN` there. If your command can write the same text a file already has,
   add its name next to `'tee'` further down too.

4. **Run** `make check` until it passes several times. Then see it for yourself: `make try && bash docs/try-bashowl.sh` opens
   a practice shell with your version.

   If its line in `_owl_reads` in `src/engine.bash` says which uses only read, remove that line: your rule now decides this. `python3 tests/lines.py`
   then still checks them.

5. **Change its line** in `src/commands.txt`, the one list of all commands: "no" becomes "partly", and the note says what is missing. Then run
   `make lists`. It writes the tables in docs/coverage.md and the numbers in the README, and `make check` fails when you forget it.

   When somebody else's change came first, git may report a conflict in those two pages. You don't have to sort that out by hand: get
   `src/commands.txt` right, run `make lists`, and both pages are right too.

Then open a pull request. GitHub runs every check on all six systems, in containers and also with commands that delete files. That takes
about ten minutes. A check that fails turns the pull request red, and the summary of the run shows the numbers for each system.

The commands are new in every run, so a run can also find an old mistake that has nothing to do with your change. The line above it
names the seed: `python3 tests/truth.py 1000 --seed 563182` makes up the same commands again.

If your command deletes files or needs root, its test runs only inside a container. Install one (`sudo apt install podman`) and run:

```
python3 tests/truth.py 1000 --image bashowl-test:13 --removals
```

The first run makes that image from `tests/Dockerfile`: Debian 13 with git, sudo and what the typing tests need. It downloads them
from Debian, so it takes a minute or two. `bashowl-test:12` and `bashowl-test:testing` work the same way, and so
do `bashowl-test:ubuntu-22.04`, `bashowl-test:ubuntu-24.04` and `bashowl-test:fedora`. `make check-others` runs those three. The tests need `git` on your computer too.

The container has no network and sees nothing of your computer except one new folder.

The random tests put `sudo`, `sudo -u NAME`, `doas`, `su -c`, `pkexec` or `bash -c` before every fourth command. `--wrapped` does it with every one, and
`make -j2 -O check-sudo` runs that on all six systems, and `run0` on the three that have it, in images with systemd. Your rule needs nothing for this. In all these tests, a
stand-in for `sudo` and each of its relatives writes down whether a preview called it, and that must never happen.

`make -j3 -O check-root` types the random commands in root's own shell, and the typing tests too.

If you change how rows are drawn or when they appear, type into a real terminal too: `make -j9 -O check-typing` does that in all six
systems, in about six minutes.

## When a command is finished

A pull request may cover less than this. `src/commands.txt` says "partly" until all of it is true:

- You have read its manual page on Debian 12, 13 and testing. Every option is handled, harmless, or declined with a reason.
- It has at least ten examples with the odd cases: missing files, folders, links, names with spaces, line breaks or a leading dash,
  variables, wildcards, missing permissions.
- The random test makes up commands with all its options, in any order, and with the same file twice. 1,000 runs on each system, inside
  containers, without one wrong preview.
- It also works behind sudo, in a pipe, after `cd`, through an alias and in a root shell.
- It takes under 20 ms in a normal folder, and under 300 ms in a folder with 100,000 files or when it asks another tool.

## When a harmless use shows a line

A command without a rule shows a line, unless `_owl_reads` in `src/engine.bash` knows that this use only reads, as with `date` or `systemctl status`.
To add one, allow exactly the options that read, not all but the bad ones. Then add the use to `READS` in `tests/lines.py`, and some that look like
it but change something to `LINES`.

## Two rules

- **Never run what the user is typing**, and never expand anything that could run code.
- **When you aren't sure, say so.** Set `why`. A wrong preview is worse than none.

## How it works

`src/bashowl.c` is a plugin that bash loads into itself. It hooks into readline, the part of bash that draws the line
you type. Unless the line is one command that only reads, it makes a copy of your shell in the background. In that copy,
`src/engine.bash` is loaded, reads the line, reads the rules of the commands in it, looks at the files, and sends back up to seven rows of text. The plugin draws them under
the line and removes them when you press Enter. Typing never waits for any of this.

`CLAUDE.md` lists the traps we already fell into. Read it before you change the plugin.
