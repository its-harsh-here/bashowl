<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/bashowl-logo-dark.svg">
    <img src="docs/bashowl-logo-light.svg" alt="bashowl" width="380">
  </picture>
</h1>

<p align="center"><b>See what a command will do while you are still typing it, before you press Enter.</b></p>

<p align="center"><img src="docs/bashowl.gif" alt="A terminal showing previews under the prompt"></p>

It works inside the bash you already have. There is no new shell to learn and no command to put in front.

> **Early prototype.** The previews help you notice mistakes. They do not replace backups.

## Try it in a minute

This installs nothing and needs no root. It opens a practice shell in a folder of sample files:

```
curl -LO https://raw.githubusercontent.com/bashowl/bashowl/main/docs/try-bashowl.sh
bash try-bashowl.sh
```

You need Linux with bash 5 or newer. It is tested on Debian 12, Debian 13, Debian testing, Ubuntu 22.04,
Ubuntu 24.04 and Fedora 45.
There is also [a page with a demo](https://bashowl.github.io/bashowl/) that runs in your browser.

To keep it, run `bash try-bashowl.sh --install` and follow the one line it prints. On Debian you can also build a package
with `make deb`, which needs `debhelper`. `bashowl off` turns it off in one terminal.
`bashowl help` lists the other words, the one setting and every command with a preview. The package also brings `man bashowl`.

## What it previews

| You type | It shows |
|---|---|
| `rm`, `rmdir`, `unlink`, `shred`, `find ... -delete`, `git clean` | every file that would go, and how big they are |
| `mv`, `cp`, `install`, `ln`, `> file`, `tee`, `dd of=` | what would be overwritten, moved or created, where backups go, and whether a link leads nowhere |
| `sed -i` | how many lines change, with the first one before and after |
| `chmod`, `chown`, `chgrp` | whose permissions, owner or group change, with a warning when everybody may write to a file |
| `touch`, `mkdir`, `mktemp`, `mkfifo`, `mknod` | what would be created, or that it is there already |
| `truncate` | how much would be cut off |
| `tar` | which files an archive would replace or create, and which archive a new one overwrites |
| `zip`, `unzip` | which files an archive would replace, create or update, and what `zip -m` deletes |
| `gzip`, `bzip2`, `xz`, `zstd` and `gunzip`, `unxz` and the rest | which files go, which new ones take their place, and which are skipped |
| `git reset --hard`, `git checkout --`, `git restore`, `git branch -D` | the edits or commits that would be lost |
| `kill`, `pkill`, `killall` | which programs would stop |
| `sudo`, `doas`, `su -c`, `pkexec`, `run0` before any of these, also `sudo -u NAME` | the same, with the rights that user has |
| `bash -c '...'`, also as in `sudo bash -c '...'` | what the code in it would do |
| `./install.sh`, `curl ... \| bash`, `ssh` | what would run, and that nobody can know in advance what it does |
| anything else that may change something | that there is no preview for it yet |

When it shows nothing, the command changes nothing, as with `ls`, `cat`, `date` or `git status`.

<!-- made by make lists: numbers -->

Our list has 840 commands: all that a standard Debian 13 installs, and 40 more. 368 of them change nothing,
so showing nothing is right. Of the other 472, 2 are complete, 51 are previewed but not with every option, and for 419
one line says that there is no preview yet. [docs/coverage.md](docs/coverage.md) has them all.

<!-- end -->

It works next to bash-completion, fzf, starship and bash-preexec, loaded before or after them. That is tested on all the systems above.

It understands your variables, aliases, wildcards and `cd somewhere && ...`. It also tells you when you may not change a file, and
that `sudo echo hi > file` does not do what it seems to.

## Two rules

1. **It never runs what you are typing.** It works on a copy of your shell and only reads. Anything that could run code, such as
   `$(...)`, is left alone. It never runs `sudo` and never asks for a password. What `sudo` would do in a folder you may not open, it can't
   see, so it says "at least" or "no preview".
2. **When it isn't sure, it says "no preview" and why.** A wrong preview is worse than none.

## How it is tested

The tests make up random commands in scratch folders, ask for each preview, really run the command, and compare. GitHub does this for every
pull request, in a container of each system and as an ordinary user. Some files in the folders are read-only, as in real life. For
`chmod`, `chown`, `touch` and their relatives, some files also belong to somebody else, and some commands run with `sudo` or as root.
These are the numbers for the code as it is now:

| System | bash | Exactly right | Of these, deletions | Said "no preview" |
|---|---|---|---|---|
| Debian 12 | 5.2.15 | 1,786 of 1,786 | 396 | 286 |
| Debian 13 | 5.2.37 | 1,771 of 1,771 | 428 | 301 |
| Debian testing | 5.3.15 | 1,795 of 1,795 | 407 | 277 |
| Ubuntu 22.04 | 5.1.16 | 1,786 of 1,786 | 425 | 286 |
| Ubuntu 24.04 | 5.2.21 | 1,779 of 1,779 | 419 | 293 |
| Fedora 45 | 5.3.15 | 1,767 of 1,767 | 399 | 305 |

Deletions are `rm`, `rmdir`, `unlink`, `shred`, `git clean` and `find`, which can also write files. About half of all commands come from a fixed list of old mistakes, and the rest are random.
[The latest runs](https://github.com/bashowl/bashowl/actions/workflows/check.yml) show their own numbers, which differ a little each time.

On each system, every run also types into a real terminal: previews, a line for every command in our list, everyday keys, 44 setups with options, traps and prompts of their own, 900 random
keys next to a plain bash, the tools named above, empty variables with `rm`, what `rm` really asks, and folders where a disk is attached.

`make check` is the short version for your own computer. It takes 15 seconds and leaves out commands that delete files.

## Known limits

- Most commands have no preview yet. For those, such as `sudo apt remove`, one dim line says so.
- It goes by the name of a command, and can't notice when a program of your own has the name of a harmless one, such as `ls`.
- Code inside another command, as in `xargs rm` and `$(rm x)`, is named but not looked into yet. With `bash -c`, that goes for code that
  sets variables and uses them, and for options other than `-x`.
- Some options of `sudo`, `su` and `run0` are not covered yet, such as `sudo -g` and `su -m`, and the preview says so.
- There may be wrong previews nobody has found yet. [docs/coverage.md](docs/coverage.md) lists the ones we know of, and every
  command with what works.
- Not covered yet: loops, `if`, brackets, several lines at once, and some options, such as `cp --reflink` and `truncate -o`.
- In `a && b`, both parts are judged on your files as they are now.
- It stops counting at 5,000 files and says "at least".
- With [ble.sh](https://github.com/akinomyoga/ble.sh) it shows nothing, because ble.sh draws the line itself. `bashowl status` says so.

## Help build it

Every command is one small file, so you don't have to understand the whole program first.
[CONTRIBUTING.md](CONTRIBUTING.md) shows how to add one, step by step, and [PLAN.md](PLAN.md) shows what comes next.

## Licence

GPL-3.0-or-later, because the plugin is loaded into bash, which uses the same licence.
