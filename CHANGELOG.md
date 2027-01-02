# Changes

## Not released yet

New:

- Previews for `chown`, `chgrp`, `touch`, `mkdir`, `mktemp`, `mkfifo`, `mknod` and `truncate`, with all their options but `truncate -o`.
- `chmod` knows all its options and modes, among them `--reference`, `-h`, `g=u` and `+t`.
- In a container such as podman's, root may not change files of users the container doesn't know. Previews know that now, and behind `sudo`
  they say "no preview" for such files.
- `chown` warns when a program loses the right to run with the rights of its owner, which happens even when it gets the same owner again.
- `tar` with all its options: unpacking with `--strip-components`, `--exclude`, `--one-top-level`, `-k`, `-U`, `--backup` or only some files,
  making an archive, adding to one (`-r`, `-u`, `-A`) and taking out of one (`--delete`). `tar cf old.tar folder` used to say nothing when it
  replaced old.tar, and `--remove-files` nothing about what it deletes. Where the tar of Ubuntu and Fedora does something else than Debian's,
  the answer is "no preview".
- Previews for `unzip` and `zip`. `unzip` says which files it would replace, which ones `-n`, `-u` and `-f` leave alone, and when it stops to
  ask. `zip` says what `-m` deletes and what `-d` takes out. Archives with a password, `zip -FS` and a few rare options get "no preview".
  `zip -sf -m` does too: it says it only shows files, and deletes them.
- Previews for `gzip`, `bzip2`, `xz`, `zstd` and their other names: `gunzip`, `uncompress`, `bunzip2`, `unxz`, `lzma`, `unlzma`, `unzstd` and
  `zstdmt`. They say which files go, which ones take their place, and which are skipped, such as links.
- `bashowl help` and a manual page, `man bashowl`. Both name every setting and every command with a preview.
- Previews for `ln`, `install`, `rmdir`, `unlink` and `shred`. `ln -s` says when the link leads nowhere.
- `mv`, `cp` and `rm` with every option in their manual pages, among them `-b`, `-u`, `-t`, `-T`, `cp --parents`, `cp -l` and `mv --exchange`.
  Backups get a line of their own: "keeps the old b.log as b.log~". Options may be shortened, as in `--rec`.
- `rm -r` warns when a disk is attached inside the folder, because what is on it goes too.
- `cp` and `install` warn when a program loses its setuid bit.
- `sed` with all its options, among them `-f`, `-z`, `-l`, `--posix` and `--follow-symlinks`. The preview names the files that `w` in a script
  writes, also without `-i`. It follows `r`, and it says where `q` ends sed, so that the files after it stay as they are.
- `sed -i.bak` says "keeps the old a.log as a.log.bak", and `sed -i'old/*'` works too. `sed -n -i s/a/b/` says that it empties the file.
- `find -fprint`, `-fprint0`, `-fprintf` and `-fls` show the file they create or overwrite, which used to be "no preview".
- `find -delete` together with `-quit`, `-links`, `-xtype`, `-ls`, `-L` or `-empty`, also where folders become empty on the way.
- A mistake in the words of `find` or in a `sed` script is shown with its reason, as in "sed stops with an error: unterminated 's' command".
- `rm d/*` in a folder with 100,000 files took over 5 seconds and showed nothing. Now it takes about 0.2: it looks at the first names and
  says "at least". `mv`, `cp`, `install`, `ln`, `rmdir`, `unlink` and `shred` say "no preview" when there are more than 1,500 names.

Behind `sudo` and its relatives:

- `sudo`, `doas`, `su -c`, `runuser`, `pkexec` and `run0` are looked through: the command behind them is previewed with the rights it would have,
  also for `sudo -u NAME`, `sudo -s` and `sudo -i`. Until now only `sudo` and `doas` without options were.
- `bash -c '...'`, `sh -c '...'` and `dash -c '...'` are looked into, also behind `sudo`. The preview knows that such a shell doesn't get your variables,
  aliases and functions.
- `pkexec`, `su -` and `sudo -i` start in another folder, and the preview says in which one.
- When `sudo` can see more than you, as in a folder you may not open, the preview says "at least", or "no preview" and why.
- `sudo mv a.log /root/` and `sudo cp a.log /root` showed what they do as if nothing could be in the way there. Now they say that you may not look inside /root.

The random tests and the typing tests now also run in root's own shell.

Silence now means that nothing changes:

- A command without a preview shows one dim line: "no preview for apt yet", or "bashowl doesn't know aws, so it can't say what this does".
- A command that runs other code says what would run, as in `./install.sh`, `curl ... | bash`, `ssh` and `xargs`. So do
  your own functions, and `$(...)` in a harmless command.
- Uses that only read stay silent, among them `date`, `sort a.txt`, `git status`, `systemctl status` and `apt list`.
- `git` shows a line for every command that isn't previewed, such as `git push` and `git stash`.
- `./mv a b` was previewed like `mv`, but it can be any program. It now says that it runs ./mv.
- Two pasted lines, `cp a b` and then `mv c d`, were read as one long `cp`. Several lines at once now get "no preview".
- `sed 's/a/b/w file'` writes a file also without `-i`, and showed nothing. It now names that file.
- `nohup` says that the output goes to nohup.out, unless it is sent elsewhere.
- With `shopt -s nocasematch`, options such as `-a` and `-A` could be mixed up.

Settings and explain:

- `BASHOWL_LIMIT=0` or a word said "some of these files could not be read", and `08` meant no limit. Now anything but a whole number from 1 up
  means the usual 5,000. A value with `$(...)` in it could even run code.
- `bashowl explain rm a b`, without quotes, looked only at `rm` and printed nothing. It now says how to use it.

Wrong previews that are fixed:

- `cp --parents build/*.o docs` showed all files as copied when `build` is read-only. `cp` makes the new folder read-only too after the first
  file, so the others can't go in. The preview now says so.
- `chmod 644 a.log` said that it changes a.log, also when the file has these permissions already. It now shows nothing then.
- `chmod 777` came with a warning, but `chmod a+w` and `chmod 666` let everybody change a file too. Now they all do.
- `chmod 600 a.log; echo hi >> b.log` said "changes the end of 2 files". Each kind of change now has its own row.
- `sudo rm /root/x` said that /root/x does not exist, when you only may not look inside /root. It now gets "no preview".
- `chown -R` and `chgrp -R` with the same owner said nothing about a setgid file in a setgid folder. Linux takes that bit off the file.
- `touch .//new` said that it creates /new. The row now names the file without the slash.
- `rm -r folder` where a disk is attached inside: the preview showed the folder as gone. It stays, and rm ends with an error. In Ubuntu 22.04
  rm also has a bug there and leaves out the file after an empty disk. The preview says which one.
- `find -delete` and `sed -i` with a single file that is attached from somewhere else, such as /etc/hosts in a container. Both previews showed
  it as gone or changed, but it stays.
- The same with `rm`, `mv`, `unlink`, `shred -u`, `ln -f`, `install`, `tar`, and `cp` with `-b`, `-lf`, `-sf` or `--remove-destination`: all of
  them showed the attached file as deleted, moved or replaced. Plain `cp` was right, because it writes into the file.
- `gunzip -f link.gz > a.gz`, where link.gz leads to a.gz or both are names of the same file, showed a new file. But the > empties the archive
  first, so gunzip fails. It now gets "no preview", and so do the other compression tools, `zip` and `unzip`.
- `sudo unzip -f` left out files in a folder that you may not open but root may, and `sudo zip -u` and `sudo zip -f` said there was nothing
  to do. They now get "no preview", and so does `sudo zip` with an old archive that you may not read: bashowl took it for a whole one.
- `rm -rf ~` and `rm -rf /etc`, typed by an ordinary user, said only "no preview". The warning that this is your home or a system folder now
  stands above it.
- `tar xf a.tar --backup` got the name of the old file wrong when the archive had numbered backups in it. It now gets "no preview".
- `rm --no-p /` is an error, because rm wants `--no-preserve-root` written out.
- `cp -rn src other && ...`: some versions call it an error when files are left alone. The preview didn't say so for folders.
- `find . -delete -name '*.log'` deletes everything, because find reads its words in order. The preview named only the logs. Also
  fixed: `-delete` used twice, `-prune`, `-print`, a missing folder, and `find ./ -delete`.
- `rm -d build/* build` deletes `build` too, once it is empty. The preview said rm would refuse.
- `rm -I` asks only with more than three names or with `-r`, and the last of `-f`, `-i` and `-I` decides. The preview always said it asks.
- `chmod 600 src src/main.c` closes the folder first and then can't reach the file. The preview showed both as changed.
- `sed -i 1d || ...` without a file is an error, and `sed -i.bak -i` keeps no backup. Both previews said otherwise.
- `find . -delete -version` deletes nothing. The preview showed everything as deleted.
- `sed -i` stops at the first folder it meets, as in `sed -i s/a/b/ *`. The preview showed the files after it as changed.
- `dd` from a file you may not read stops before it writes anything. The preview showed the other file as created or replaced.
- `mv notes.txt link.txt`, where `link.txt` is a link to `notes.txt`, replaces the link. The preview said they are the same file.
- `cp -r docs/* docs src/` copies a folder inside `docs` only once and refuses the second copy. The preview showed both.
- `cp a.log a.log docs` copies the file once and is no error. The preview said cp refuses.
- `cp -a link link// docs` is an error, because the second name means the folder behind the link. The preview said cp copies it once. It now says "no preview".
- `cp` without `-r` skips a link to a folder. The preview showed the link as copied.
- `cp -r` and `mv` of a folder onto a link are refused. The preview showed files behind the link as changed.
- `mv build// src` and `cp -r -- -dir new`: slashes at the end and a dash in front gave a wrong target.
- `mv` and `cp` obey the last of `-i` and `-n`, and for `mv` also `-f`. In `mv -n -f a.log b.log` the preview said b.log stays. They say "it will
  ask before overwriting" only when there is something to overwrite.
- `mv src link/inc docs`, where `link` is a link to `src`, showed both as moved. The second is gone by then. It now gets "no preview".
- `rm a.log < nofile` showed a.log as deleted, but bash can't open nofile, so nothing runs. The same goes for every command with `<`.
- `echo hi > b.log > nodir/x` empties b.log before it fails. The preview showed nothing.
- `chmod -R 600 -- -dir`, with a name that starts with a dash, took the folder for an empty one and missed that chmod locks itself out.
- `chmod a.log 600` is an error, because the mode comes first. The preview showed a.log as changed.
- `sed -i s/a/b/ a.log -E` and `sed -i a.log -e 1d`: options after the names were read wrongly, and the preview showed nothing.
- `tar -C docs -xf t.tar -C img` unpacks into docs/img, because each `-C` starts from the one before it.
- `git checkout` and `git restore` with a name git doesn't know, and `git reset --hard -- HEAD`, change nothing. The preview showed changes.
- `sudo cd src; rm *` deletes what is in the folder you are in, because sudo can't run `cd`. The preview showed the files in src. The same goes
  for `env cd` and `nohup cd`.
- `x="rm a.log"; $x b.log`, typed as two lines, deletes both files. The preview showed only b.log. And `$x rm a.log` with an empty `x` showed nothing.
- `builtin rm a.log` is an error, because rm isn't built into bash. The preview showed a.log as deleted.
- `dd` into a link shows the file the link points to, and `dd` from a folder is an error.
- `sed 1d nofile || rm a.log` showed nothing. It now shows the deletion, with "only if the part before || fails".
- `mv other/link other`, where the link leads nowhere, is refused, because both names are the same link. The preview showed it as moved.
- `cp` of a link that leads nowhere is an error without `-d` or `-r`. The preview showed a new file.
- `cp -f a.log link.txt`, where the link leads to a file you may not change, replaces the link and leaves the file alone. The preview showed the
  file as changed.
- `mv` with 1,000 names took 2.4 seconds. It now takes 0.1.
- `rm -r link/`, where `link` is a link to a folder, deletes everything in that folder and keeps the link. The preview said rm refuses.
- `git clean -ffd` also deletes other git repositories inside this one. The preview left them out.
- `git clean -f` left out files with a quote, a backslash or a line break in their name.
- `git clean -d` deletes without `-f` when git's setting clean.requireForce is off. The preview said it does nothing.
- `tee nodir/../new.txt new.txt`, where `nodir` doesn't exist, creates new.txt through the second name. The preview showed nothing created.
- `rm`, `chmod` and `tee` count a file once, also when it comes up twice as `a.log ./a.log`.
- On a system without `diff`, such as Fedora's container image, `sed -i` showed that nothing changes. It now says "no preview: this needs diff".
- A command with no words after it, as in `rm && cp a b` or `git && cp a b`, mostly ends with an error. The preview took it for a success.

When a command asks:

- `rm` says when it will ask about a read-only file, and how many there are. It knows when rm won't ask: with `-f`, with `sudo`,
  as root, and when its input isn't a terminal, as in `ls | rm a.log`.
- "it will ask before deleting" could fall off the end when several names had mistakes. It now comes first.
- `mv -i link folder docs`, where both would get the same name in docs, asks before it refuses the folder. The preview didn't say so.
- `echo hi |& rm a.log` was read as two separate commands.

New "no preview" answers, where the answer isn't clear:

- `rm -r` with a folder you may not look inside. The preview showed it as deleted, but rm mostly fails there.
- `0<&-` and the like. The preview took them for file names.
- `sed -i` with the same file twice, or with a file that is also the backup of another.
- `>` onto a file that the command itself works on, as in `mv b.log new > b.log`.
- `pkill -u root name` and other options with a word after them, and `killall` with two names. They showed nothing.
- `find -delete` with folders inside each other, with `-L` where there are links, or with some mixes of `-empty`, `-links`, `-xtype` or `-writable`.
- `sed` scripts that run other programs, with `e`.
- `LC_ALL=C sed -i ...`: bashowl doesn't know how sed then reads the letters.
- `mv` or `cp -r` with two different folders of the same name, or `cp -r` with a name inside a folder that an earlier one changes.
- What comes after `&&` or `||` when `mv -n` or `cp -n` leaves a file alone: some versions, such as mv on Ubuntu 24.04, call that an error.
- `rm -r link/ a.log`: a link with a slash at the end, next to other names. Also `rm -df link/` and `rm -df folder/.`, which end differently in different versions of rm, and
  `rm -rf folder folder/.`, where rm refuses the second name only if it is still there.
- `chmod -h`, which Debian testing has. The preview took `-h` for the permissions to set.
- `rm` with several names, when one goes through a link or `..` after a folder that is deleted first.

When a variable is empty:

- As an ordinary user, `rm -rf $x/*` said only "no preview: you may not change what is in /". It now says "$x is empty here" too, as
  every "no preview" does.
- `rm -rf /` said "this is your entire system", but not that rm refuses it. So in `rm -rf / && rm a.log` the preview showed a.log as deleted.
  With `--no-preserve-root`, which rm obeys, it now shows what would go.
- `cd $x && rm -rf *` goes to your home folder when x is empty. The preview showed the files of the folder you were in.
- `: ${x:=build}; rm -rf $x/` and `printf -v x build; rm -rf $x/` said that x is empty. They now get "no preview".

In your shell:

- Pressing Tab twice where a command goes listed 38 inner functions of bashowl, such as `_owl_rm`. `set` and `declare -F` did too. They
  are gone. The only name it adds is the command `bashowl`.
- After a key such as Alt-X or F5 that you gave a command with `bind -x`, the end of a preview row could stay next to your line and look like
  part of it, as in `mv draft.txt notes.txtes.txt`.
- It is now tested next to bash-completion, fzf, starship and bash-preexec, loaded before or after them.
- With ble.sh there are no previews, because ble.sh draws the line itself. A new terminal says so when ble.sh is loaded first, and
  `bashowl status` always does. Before, it only said "bashowl is on".
- After an update, or when bashowl is removed, shells that are still open say "no preview: bashowl was updated or removed, so open a new terminal".
- With `set -k`, no preview came at all, without a reason. It now says "no preview: set -k is on".

On 32-bit systems:

- No command got a preview, and nothing said so. They work now, and every pull request is tested there.

For Debian:

- There is a Debian source package in `debian/`, with its own tests. It isn't in Debian yet. `make deb` now builds with it and needs `debhelper`.
- GitHub builds the packages for amd64 and arm64 and tests each on a computer of that kind, for every pull request and every tag. Nothing is released yet.

For people who add commands:

- Each command has its own file in `src/rules/`. It says at its top which options it handles, and is read only when somebody types that command.

## 0.0

The first version people can try. It is a prototype for bash.

- Previews for rm, mv, cp, find -delete, sed -i, chmod, tar, dd, tee, file redirects, kill,
  and the git commands that throw work away.
- One file to try it without installing: try-bashowl.sh.
