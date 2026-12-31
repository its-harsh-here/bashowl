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

You need Linux with bash 5 or newer. It is tested on Debian 12, Debian 13, Debian testing and Ubuntu 24.04.
There is also [a page with a demo](https://bashowl.github.io/bashowl/) that runs in your browser.

To keep it, run `bash try-bashowl.sh --install` and follow the one line it prints. On Debian you can also build a package
with `make deb`. `bashowl off` turns it off in one terminal.

## What it previews

| You type | It shows |
|---|---|
| `rm`, `find ... -delete`, `git clean` | every file that would go, and how big they are |
| `mv`, `cp`, `> file`, `tee`, `dd of=` | what would be overwritten, moved or created |
| `sed -i` | how many lines change, with the first one before and after |
| `chmod` | what changes, with a warning for 777 |
| `tar x` | which existing files the archive would replace |
| `git reset --hard`, `git checkout --`, `git restore`, `git branch -D` | the edits or commits that would be lost |
| `kill`, `pkill`, `killall` | which programs would stop |

It understands your variables, aliases, wildcards and `cd somewhere && ...`. It also tells you when you may not change a file, and
that `sudo echo hi > file` does not do what it seems to.

## Two rules

1. **It never runs what you are typing.** It works on a copy of your shell and only reads. Anything that could run code, such as
   `$(...)`, is left alone.
2. **When it isn't sure, it says "no preview" and why.** A wrong preview is worse than none.

## How it is tested

`make check` makes up random commands in scratch folders, asks for each preview, really runs the command, and compares.
Results for version 0.0, leaving out commands that delete files:

| System | bash | Previews | Exactly right | Said "no preview" |
|---|---|---|---|---|
| Debian 12 | 5.2.15 | 2,625 | 2,625 | 375 |
| Debian 13 | 5.2.37 | 2,625 | 2,625 | 375 |
| Debian testing | 5.3.15 | 2,625 | 2,625 | 375 |
| Ubuntu 24.04 | 5.2.21 | 2,588 | 2,588 | 412 |

Some files in the scratch folders are read-only, as in real life, and the commands run as an ordinary user. The Debian runs
happen in containers. In this table those had no git, so its git previews are from Ubuntu only. The tests now use Debian images with
git, made from `tests/Dockerfile`, and compare the git previews there too.

Commands that delete files run only inside containers, with `make check-debian`. Three runs in a row, with the code as it is now.
About a quarter of these commands come from the fixed list of old mistakes, and the rest are random:

| System | `rm` | `find -delete` | `git clean` | Exactly right |
|---|---|---|---|---|
| Debian 12 | 621 | 280 | 132 | all 1,033 |
| Debian 13 | 672 | 251 | 140 | all 1,063 |
| Debian testing | 587 | 264 | 136 | all 987 |

## Known limits

- For a command it doesn't know, such as `sudo apt remove`, it shows nothing. So an empty screen does not mean the command is harmless.
- There may be wrong previews nobody has found yet. [docs/coverage.md](docs/coverage.md) lists the ones we know of, and every
  command with what works.
- Not covered yet: loops, `if`, brackets, here-documents, and options such as `cp -u` and `mv -b`.
- In `a && b`, both parts are judged on your files as they are now.
- It stops counting at 5,000 files and says "at least".
- It has not been tested next to fzf, bash-completion, starship or ble.sh.

## Help build it

Every command is one small function, so you don't have to understand the whole program first.
[CONTRIBUTING.md](CONTRIBUTING.md) shows how to add one, step by step, and [PLAN.md](PLAN.md) shows what comes next.

## Licence

GPL-3.0-or-later, because the plugin is loaded into bash, which uses the same licence.
