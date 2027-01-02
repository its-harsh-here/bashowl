# Coverage

Every command a standard Debian 13 installs, what kind of command it is, and whether bashowl supports it today, in version 0.0.

<!-- made by make lists: numbers -->

| Kind | What it means | yes | partly | no |
|---|---|---|---|---|
| 1 | Changes things, and reading shows what | 0 | 31 | 221 |
| 2 | Can be asked to simulate | 0 | 0 | 5 |
| 3 | Can be looked up | 0 | 3 | 49 |
| 4 | Only reads, or changes only this shell | 368 | 0 | 0 |
| 5 | Runs other code, or does what you decide inside it | 0 | 10 | 113 |
| | **All 800** | **368** | **44** | **388** |

<!-- end -->

- **yes**: bashowl gives the right answer. For commands that change nothing (kind 4), that is showing nothing.
- **partly**: there is a preview, but not for every option in the manual page, or it isn't checked in every place yet. Most of the missing options are declined with a reason.
  The wrong previews we know of are listed below. More than 1,500 names at once get "at least" from `rm` and "no preview" from `mv`, `cp`,
  `install`, `ln`, `rmdir`, `unlink`, `shred` and the zip and compression tools. `gzip -r` and its relatives look at the first 500 files, and `unzip` at
  the first 1,000 in an archive, and then say "at least".
- **no**: one dim line says that there is no preview yet, or what would run. A command that isn't in this list gets such a line too. Uses that
  only read show nothing, such as `date`, `sort a.txt` and `systemctl status`. bashowl knows these only for the more common commands, so for others
  the line also comes when nothing would change. `python3 tests/lines.py` checks every command in this list.

## Known wrong previews

None at the moment.

When you find another, write it here, or better, fix it and add a line to `KNOWN` in tests/truth.py, so that every run tries it.

The random part of `make check` and `make check-debian` makes up options in any order, the same file twice, a folder together with what is
in it, links, and several `<` and `>` in one line. It finds only what it makes up. Files of other users, `sudo` and a root shell it tries only for
`chmod`, `chown`, `chgrp`, `touch`, `mkdir`, `mktemp`, `mkfifo`, `mknod` and `truncate`. It doesn't yet try commands that depend on what an earlier part of the line did.

## Known silence that misleads

bashowl goes by the name of a command. When a program of your own is called `ls`, or `PATH` leads to another one, it can't notice. It does
notice your own functions and aliases, and a path such as `./ls`.

When a file has two names (a hard link), writing to one changes both. The preview shows only the one that was typed.

## How this list was made

- The list is [src/commands.txt](../src/commands.txt), and the tables on this page are made from it. To change one, change its line there and
  run `make lists`.
- "Standard" means the packages with priority required, important or standard in Debian 13.8 (amd64), and everything they depend on
  or recommend. The package list was checked against Debian's signature. A star marks a package that comes only as a recommendation.
- The commands are the files those packages put into `bin` and `sbin`, the other names Debian gives them, such as `vi`, and the 53 commands
  built into bash that have no file. The kernel and the boot loader are left out, because they depend on the computer.
- deb.debian.org can't be reached from the cloud session, so the files were read from the package records inside Debian 13 images. No image had the other
  eleven. fdisk, ifupdown, pciutils, reportbug, python3-debianbts, traceroute, netcat-traditional, dhcpcd-base and
  apt-listchanges were read from Ubuntu 24.04, and wtmpdb is from memory. util-linux-extra is from Debian's file list and
  changelog. These may differ by a name or two.
- The status was checked by asking for a preview of every command with one file name. The kind comes from what the command is for, not yet
  from reading every manual page. That happens when a command is worked on, so expect corrections.
- A command that does several things has the kind of its most dangerous use, and the note says when it is harmless.

## In a standard Debian 13

<!-- made by make lists: standard -->

| Command | Package | Kind | Today | Note |
|---|---|---|---|---|
| `.` | bash (built in) | 5 | no | makes later parts of the line "no preview" |
| `:` | bash (built in) | 4 | yes |  |
| `[` | coreutils | 4 | yes |  |
| `accessdb` | man-db | 1 | no |  |
| `add-shell` | debianutils | 1 | no |  |
| `addgroup` | adduser | 1 | no |  |
| `adduser` | adduser | 1 | no |  |
| `agetty` | util-linux | 5 | no |  |
| `alias` | bash (built in) | 4 | yes | changes only this shell |
| `apropos` | man-db | 4 | yes |  |
| `apt` | apt | 2 | no | -s only simulates, as in apt-get |
| `apt-cache` | apt | 4 | yes |  |
| `apt-cdrom` | apt | 1 | no |  |
| `apt-config` | apt | 4 | yes |  |
| `apt-extracttemplates` | apt-utils | 1 | no |  |
| `apt-ftparchive` | apt-utils | 1 | no |  |
| `apt-get` | apt | 2 | no | -s only simulates, needs no root, about 20 ms |
| `apt-listchanges` | apt-listchanges | 4 | yes |  |
| `apt-mark` | apt | 1 | no |  |
| `apt-sortpkgs` | apt-utils | 1 | no |  |
| `arch` | coreutils | 4 | yes |  |
| `arpd` | iproute2 | 5 | no |  |
| `awk` | mawk | 5 | no | print > file writes; system() runs code |
| `b2sum` | coreutils | 4 | yes |  |
| `badblocks` | e2fsprogs | 1 | no | only -w and -n write |
| `base32` | coreutils | 4 | yes |  |
| `base64` | coreutils | 4 | yes |  |
| `basename` | coreutils | 4 | yes |  |
| `basenc` | coreutils | 4 | yes |  |
| `bash` | bash | 5 | partly | bash -c is looked into, and other options and scripts get a line |
| `bashbug` | bash | 4 | yes |  |
| `bg` | bash (built in) | 4 | yes |  |
| `bind` | bash (built in) | 4 | yes | changes only this shell |
| `biosdecode` | dmidecode | 4 | yes |  |
| `bits` | util-linux-extra | 4 | yes |  |
| `blkdeactivate` | dmsetup * | 3 | no |  |
| `blkdiscard` | util-linux | 1 | no |  |
| `blkid` | util-linux | 4 | yes |  |
| `blkpr` | util-linux-extra | 1 | no |  |
| `blkzone` | util-linux | 1 | no |  |
| `blockdev` | util-linux | 1 | no | only the --set, --flushbufs and --rereadpt options |
| `break` | bash (built in) | 4 | yes |  |
| `bridge` | iproute2 | 3 | no |  |
| `bsd-mailx` | bsd-mailx * | 5 | no |  |
| `builtin` | bash (built in) | 5 | partly | only looks at the command behind it |
| `bunzip2` | bzip2 | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `busctl` | systemd | 5 | no |  |
| `bzcat` | bzip2 | 4 | yes |  |
| `bzcmp` | bzip2 | 4 | yes |  |
| `bzdiff` | bzip2 | 4 | yes |  |
| `bzegrep` | bzip2 | 4 | yes |  |
| `bzexe` | bzip2 | 1 | no |  |
| `bzfgrep` | bzip2 | 4 | yes |  |
| `bzgrep` | bzip2 | 4 | yes |  |
| `bzip2` | bzip2 | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `bzip2recover` | bzip2 | 1 | no |  |
| `bzless` | bzip2 | 4 | yes |  |
| `bzmore` | bzip2 | 4 | yes |  |
| `c_rehash` | openssl | 1 | no |  |
| `caller` | bash (built in) | 4 | yes |  |
| `capsh` | libcap2-bin | 5 | no |  |
| `captoinfo` | ncurses-bin | 4 | yes |  |
| `cat` | coreutils | 4 | yes |  |
| `catman` | man-db | 1 | no |  |
| `cd` | bash (built in) | 4 | yes | followed, so a later part of the line is judged in the right folder |
| `cfdisk` | fdisk | 1 | no | asks for each step |
| `chage` | passwd | 1 | no |  |
| `chardet` | python3-chardet | 4 | yes |  |
| `chardetect` | python3-chardet | 4 | yes |  |
| `chattr` | e2fsprogs | 1 | no |  |
| `chcon` | coreutils | 1 | no |  |
| `chcpu` | util-linux | 1 | no |  |
| `chfn` | passwd | 1 | no |  |
| `chgpasswd` | passwd | 1 | no |  |
| `chgrp` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like; links inside a folder with -R -H are declined |
| `chmem` | util-linux | 1 | no |  |
| `chmod` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like, and warnings for system folders |
| `choom` | util-linux | 3 | no | or runs a command with these settings |
| `chown` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like, and warnings for system folders; links inside a folder with -R -H are declined |
| `chpasswd` | passwd | 1 | no |  |
| `chroot` | coreutils | 5 | no |  |
| `chrt` | util-linux | 3 | no | or runs a command with these settings |
| `chsh` | passwd | 1 | no |  |
| `cksum` | coreutils | 4 | yes |  |
| `clear` | ncurses-bin | 4 | yes |  |
| `clear_console` | bash | 4 | yes |  |
| `cmp` | diffutils | 4 | yes |  |
| `col` | bsdextrautils | 4 | yes |  |
| `colcrt` | bsdextrautils | 4 | yes |  |
| `colrm` | bsdextrautils | 4 | yes |  |
| `column` | bsdextrautils | 4 | yes |  |
| `comm` | coreutils | 4 | yes |  |
| `command` | bash (built in) | 5 | partly | only looks at the command behind it |
| `compgen` | bash (built in) | 4 | yes |  |
| `complete` | bash (built in) | 4 | yes | changes only this shell |
| `compopt` | bash (built in) | 4 | yes | changes only this shell |
| `continue` | bash (built in) | 4 | yes |  |
| `corelist` | perl | 4 | yes |  |
| `coresched` | util-linux-extra | 5 | no |  |
| `cp` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo. --reflink, and several names that have to do with each other with some options, are declined |
| `cpan` | perl | 5 | no |  |
| `cpan5.40-x86_64-linux-gnu` | libperl5.40 | 5 | no |  |
| `cpio` | cpio | 1 | no |  |
| `cron` | cron | 5 | no |  |
| `crontab` | cron | 1 | no | -r deletes all your timed jobs without asking; -l only reads |
| `csplit` | coreutils | 1 | no |  |
| `ctrlaltdel` | util-linux-extra | 1 | no |  |
| `ctstat` | iproute2 | 4 | yes |  |
| `cut` | coreutils | 4 | yes |  |
| `dash` | dash | 5 | partly | the same as sh |
| `date` | coreutils | 1 | no | only -s changes something |
| `dbus-cleanup-sockets` | dbus-bin | 1 | no |  |
| `dbus-daemon` | dbus-daemon | 5 | no |  |
| `dbus-monitor` | dbus-bin | 4 | yes |  |
| `dbus-run-session` | dbus-daemon | 5 | no |  |
| `dbus-send` | dbus-bin | 5 | no |  |
| `dbus-update-activation-environment` | dbus-bin | 1 | no |  |
| `dbus-uuidgen` | dbus-bin | 1 | no |  |
| `dcb` | iproute2 | 3 | no |  |
| `dd` | coreutils | 1 | partly | writing into part of a file is declined |
| `deb-systemd-helper` | init-system-helpers | 1 | no |  |
| `deb-systemd-invoke` | init-system-helpers | 3 | no |  |
| `debconf` | debconf | 5 | no |  |
| `debconf-apt-progress` | debconf | 5 | no |  |
| `debconf-communicate` | debconf | 1 | no |  |
| `debconf-copydb` | debconf | 1 | no |  |
| `debconf-escape` | debconf | 4 | yes |  |
| `debconf-set-selections` | debconf | 1 | no |  |
| `debconf-show` | debconf | 4 | yes |  |
| `debianbts` | python3-debianbts | 4 | yes |  |
| `debugfs` | e2fsprogs | 1 | no | only with -w |
| `declare` | bash (built in) | 4 | yes |  |
| `delgroup` | adduser | 1 | no |  |
| `deluser` | adduser | 1 | no |  |
| `delv` | bind9-dnsutils | 4 | yes |  |
| `depmod` | kmod | 1 | no |  |
| `devlink` | iproute2 | 3 | no |  |
| `df` | coreutils | 4 | yes |  |
| `dh_bash-completion` | bash-completion | 1 | no |  |
| `dhcpcd` | dhcpcd-base | 5 | no |  |
| `diff` | diffutils | 4 | yes |  |
| `diff3` | diffutils | 4 | yes |  |
| `dig` | bind9-dnsutils | 4 | yes |  |
| `dir` | coreutils | 4 | yes |  |
| `dircolors` | coreutils | 4 | yes |  |
| `dirname` | coreutils | 4 | yes |  |
| `dirs` | bash (built in) | 4 | yes |  |
| `disown` | bash (built in) | 4 | yes | changes only this shell |
| `dmesg` | util-linux | 1 | no | only -c, -C and the console options |
| `dmidecode` | dmidecode | 4 | yes |  |
| `dmsetup` | dmsetup * | 3 | no |  |
| `dmstats` | dmsetup * | 4 | yes |  |
| `dnsdomainname` | hostname | 4 | yes |  |
| `dnstap-read` | bind9-dnsutils | 4 | yes |  |
| `domainname` | hostname | 1 | no | only with a new name |
| `dotlockfile` | liblockfile-bin | 1 | no |  |
| `dpkg` | dpkg | 2 | no | --dry-run (also --no-act) only simulates |
| `dpkg-deb` | dpkg | 1 | no | -x and -e unpack; -b makes a package |
| `dpkg-divert` | dpkg | 1 | no |  |
| `dpkg-maintscript-helper` | dpkg | 1 | no |  |
| `dpkg-preconfigure` | debconf | 5 | no |  |
| `dpkg-query` | dpkg | 4 | yes |  |
| `dpkg-realpath` | dpkg | 4 | yes |  |
| `dpkg-reconfigure` | debconf | 5 | no |  |
| `dpkg-split` | dpkg | 1 | no |  |
| `dpkg-statoverride` | dpkg | 1 | no |  |
| `dpkg-trigger` | dpkg | 1 | no |  |
| `du` | coreutils | 4 | yes |  |
| `dumpe2fs` | e2fsprogs | 4 | yes |  |
| `e2freefrag` | e2fsprogs | 4 | yes |  |
| `e2fsck` | e2fsprogs | 1 | no | -n only reads |
| `e2image` | e2fsprogs | 1 | no |  |
| `e2label` | e2fsprogs | 1 | no |  |
| `e2mmpstatus` | e2fsprogs | 4 | yes |  |
| `e2scrub` | e2fsprogs | 1 | no |  |
| `e2scrub_all` | e2fsprogs | 1 | no |  |
| `e2undo` | e2fsprogs | 1 | no |  |
| `e4crypt` | e2fsprogs | 1 | no |  |
| `e4defrag` | e2fsprogs | 1 | no |  |
| `echo` | coreutils | 4 | yes |  |
| `editor` | nano | 5 | no | an editor: what changes is decided inside it |
| `egrep` | grep | 4 | yes |  |
| `enable` | bash (built in) | 4 | yes | changes only this shell |
| `enc2xs` | perl | 1 | no |  |
| `encguess` | perl | 4 | yes |  |
| `enosys` | util-linux-extra | 5 | no |  |
| `env` | coreutils | 5 | partly | options are declined |
| `envsubst` | gettext-base | 4 | yes |  |
| `eqn` | groff-base | 4 | yes |  |
| `eval` | bash (built in) | 5 | no | makes later parts of the line "no preview" |
| `ex` | vim-tiny | 5 | no | an editor: what changes is decided inside it |
| `exec` | bash (built in) | 5 | no | makes later parts of the line "no preview" |
| `exicyclog` | exim4-base * | 1 | no |  |
| `exigrep` | exim4-base * | 4 | yes |  |
| `exim` | exim4-daemon-light * | 5 | no |  |
| `exim4` | exim4-daemon-light * | 5 | no |  |
| `exim_checkaccess` | exim4-base * | 4 | yes |  |
| `exim_convert4r4` | exim4-base * | 1 | no |  |
| `exim_dbmbuild` | exim4-base * | 1 | no |  |
| `exim_dumpdb` | exim4-base * | 4 | yes |  |
| `exim_fixdb` | exim4-base * | 1 | no |  |
| `exim_id_update` | exim4-base * | 1 | no |  |
| `exim_lock` | exim4-base * | 5 | no |  |
| `exim_msgdate` | exim4-base * | 4 | yes |  |
| `exim_tidydb` | exim4-base * | 1 | no |  |
| `eximstats` | exim4-base * | 4 | yes |  |
| `exinext` | exim4-base * | 4 | yes |  |
| `exipick` | exim4-base * | 4 | yes |  |
| `exiqgrep` | exim4-base * | 4 | yes |  |
| `exiqsumm` | exim4-base * | 4 | yes |  |
| `exit` | bash (built in) | 4 | yes |  |
| `exiwhat` | exim4-base * | 4 | yes |  |
| `expand` | coreutils | 4 | yes |  |
| `expiry` | passwd | 1 | no |  |
| `export` | bash (built in) | 4 | yes | changes only this shell |
| `expr` | coreutils | 4 | yes |  |
| `factor` | coreutils | 4 | yes |  |
| `fadvise` | util-linux-extra | 1 | no |  |
| `faillock` | libpam-modules-bin | 1 | no | only --reset changes something |
| `fallocate` | util-linux | 1 | no |  |
| `false` | coreutils | 4 | yes |  |
| `fc` | bash (built in) | 5 | no | runs an earlier command again |
| `fdisk` | fdisk | 1 | no | asks for each step; -l only reads |
| `fg` | bash (built in) | 4 | yes |  |
| `fgrep` | grep | 4 | yes |  |
| `file` | file | 4 | yes |  |
| `filefrag` | e2fsprogs | 4 | yes |  |
| `fincore` | util-linux-extra | 4 | yes |  |
| `find` | findutils | 1 | partly | every option but -exec and -ok, which need 0.5; still to come with 0.6: root's shell. With -delete, -files0-from, links with -L and a few mixes are declined |
| `findfs` | util-linux | 4 | yes |  |
| `findmnt` | util-linux | 4 | yes |  |
| `flock` | util-linux | 5 | no |  |
| `fmt` | coreutils | 4 | yes |  |
| `fold` | coreutils | 4 | yes |  |
| `free` | procps | 4 | yes |  |
| `fsck` | util-linux | 1 | no | -N only shows what would run |
| `fsck.cramfs` | util-linux-extra | 1 | no |  |
| `fsck.ext2` | e2fsprogs | 1 | no | -n only reads |
| `fsck.ext3` | e2fsprogs | 1 | no | -n only reads |
| `fsck.ext4` | e2fsprogs | 1 | no | -n only reads |
| `fsck.minix` | util-linux-extra | 1 | no |  |
| `fsfreeze` | util-linux | 1 | no |  |
| `fstab-decode` | sysvinit-utils | 5 | no |  |
| `fstrim` | util-linux | 1 | no |  |
| `fuser` | psmisc * | 3 | no | only -k stops programs |
| `genl` | iproute2 | 4 | yes |  |
| `geqn` | groff-base | 4 | yes |  |
| `getcap` | libcap2-bin | 4 | yes |  |
| `getconf` | libc-bin | 4 | yes |  |
| `getent` | libc-bin | 4 | yes |  |
| `getopt` | util-linux | 4 | yes |  |
| `getopts` | bash (built in) | 4 | yes |  |
| `getpcaps` | libcap2-bin | 4 | yes |  |
| `gettext` | gettext-base | 4 | yes |  |
| `gettext.sh` | gettext-base | 4 | yes |  |
| `getty` | util-linux | 5 | no |  |
| `gpasswd` | passwd | 1 | no |  |
| `gpic` | groff-base | 4 | yes |  |
| `grep` | grep | 4 | yes |  |
| `groff` | groff-base | 5 | no |  |
| `grog` | groff-base | 4 | yes |  |
| `grops` | groff-base | 4 | yes |  |
| `grotty` | groff-base | 4 | yes |  |
| `groupadd` | passwd | 1 | no |  |
| `groupdel` | passwd | 1 | no |  |
| `groupmod` | passwd | 1 | no |  |
| `groups` | coreutils | 4 | yes |  |
| `grpck` | passwd | 1 | no | -r only reads |
| `grpconv` | passwd | 1 | no |  |
| `grpunconv` | passwd | 1 | no |  |
| `gtbl` | groff-base | 4 | yes |  |
| `gunzip` | gzip | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `gzexe` | gzip | 1 | no |  |
| `gzip` | gzip | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `h2ph` | perl | 1 | no |  |
| `h2xs` | perl | 1 | no |  |
| `halt` | systemd-sysv | 3 | no | the whole machine |
| `hardlink` | util-linux | 1 | no |  |
| `hash` | bash (built in) | 4 | yes | changes only this shell |
| `hd` | bsdextrautils | 4 | yes |  |
| `head` | coreutils | 4 | yes |  |
| `help` | bash (built in) | 4 | yes |  |
| `helpztags` | vim-common | 1 | no |  |
| `hexdump` | bsdextrautils | 4 | yes |  |
| `history` | bash (built in) | 1 | no | -c forgets the list, -w writes it to a file |
| `host` | bind9-host | 4 | yes |  |
| `hostid` | coreutils | 4 | yes |  |
| `hostname` | hostname | 1 | no | only with a new name |
| `hostnamectl` | systemd | 1 | no | only the set commands |
| `hwclock` | util-linux-extra | 1 | no | --show only reads |
| `i386` | util-linux | 5 | no |  |
| `iconv` | libc-bin | 4 | yes |  |
| `iconvconfig` | libc-bin | 1 | no |  |
| `id` | coreutils | 4 | yes |  |
| `ifdown` | ifupdown | 3 | no |  |
| `ifquery` | ifupdown | 4 | yes |  |
| `ifup` | ifupdown | 3 | no |  |
| `inetutils-telnet` | inetutils-telnet | 5 | no |  |
| `infocmp` | ncurses-bin | 4 | yes |  |
| `infotocap` | ncurses-bin | 4 | yes |  |
| `init` | systemd-sysv | 3 | no | the whole machine |
| `insmod` | kmod | 3 | no |  |
| `install` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo. -s on what isn't a program, --strip-program, -C with -p or with two files of one name, and -d with a mode that closes the way to a later name are declined |
| `installkernel` | debianutils | 1 | no |  |
| `instmodsh` | perl | 1 | no |  |
| `invoke-rc.d` | init-system-helpers | 3 | no |  |
| `ionice` | util-linux | 3 | no | or runs a command with these settings |
| `ip` | iproute2 | 3 | no | show commands only read |
| `ipcmk` | util-linux | 1 | no |  |
| `ipcrm` | util-linux | 3 | no |  |
| `ipcs` | util-linux | 4 | yes |  |
| `ischroot` | debianutils | 4 | yes |  |
| `isosize` | util-linux | 4 | yes |  |
| `jobs` | bash (built in) | 4 | yes |  |
| `join` | coreutils | 4 | yes |  |
| `journalctl` | systemd | 1 | no | only --vacuum, --rotate, --flush and such |
| `json_pp` | perl | 4 | yes |  |
| `kernel-install` | systemd | 1 | no |  |
| `kill` | procps | 3 | partly | the shell's own kill |
| `killall` | psmisc * | 3 | partly | only one name |
| `killall5` | sysvinit-utils | 3 | no |  |
| `kmod` | kmod | 3 | no |  |
| `last` | wtmpdb | 4 | yes |  |
| `ld.so` | libc-bin | 5 | no |  |
| `ldattach` | util-linux | 1 | no |  |
| `ldconfig` | libc-bin | 1 | no |  |
| `ldd` | libc-bin | 4 | yes |  |
| `less` | less | 4 | yes |  |
| `lessecho` | less | 4 | yes |  |
| `lessfile` | less | 4 | yes |  |
| `lesskey` | less | 1 | no |  |
| `lesspipe` | less | 4 | yes |  |
| `let` | bash (built in) | 4 | yes |  |
| `lexgrog` | man-db | 4 | yes |  |
| `lft` | traceroute | 4 | yes |  |
| `lft.db` | traceroute | 4 | yes |  |
| `libnetcfg` | perl | 4 | yes |  |
| `link` | coreutils | 1 | no |  |
| `linux32` | util-linux | 5 | no |  |
| `linux64` | util-linux | 5 | no |  |
| `ln` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo |
| `lnstat` | iproute2 | 4 | yes |  |
| `local` | bash (built in) | 4 | yes |  |
| `locale` | libc-bin | 4 | yes |  |
| `locale-gen` | locales | 1 | no |  |
| `localectl` | systemd | 1 | no | only the set commands |
| `localedef` | libc-bin | 1 | no |  |
| `logger` | bsdutils | 1 | no |  |
| `login` | login | 5 | no |  |
| `loginctl` | systemd | 3 | no | status and list commands only read |
| `logname` | coreutils | 4 | yes |  |
| `logout` | bash (built in) | 4 | yes | changes only this shell |
| `logrotate` | logrotate | 2 | no | -d only simulates |
| `logsave` | logsave | 5 | no |  |
| `look` | bsdextrautils | 4 | yes |  |
| `losetup` | mount | 3 | no |  |
| `ls` | coreutils | 4 | yes |  |
| `lsattr` | e2fsprogs | 4 | yes |  |
| `lsb_release` | lsb-release * | 4 | yes |  |
| `lsblk` | util-linux | 4 | yes |  |
| `lscpu` | util-linux | 4 | yes |  |
| `lsfd` | util-linux-extra | 4 | yes |  |
| `lsipc` | util-linux | 4 | yes |  |
| `lsirq` | util-linux-extra | 4 | yes |  |
| `lslocks` | util-linux | 4 | yes |  |
| `lslogins` | util-linux | 4 | yes |  |
| `lsmem` | util-linux | 4 | yes |  |
| `lsmod` | kmod | 4 | yes |  |
| `lsns` | util-linux | 4 | yes |  |
| `lsof` | lsof | 4 | yes |  |
| `lspci` | pciutils | 4 | yes |  |
| `lzcat` | xz-utils | 4 | yes |  |
| `lzcmp` | xz-utils | 4 | yes |  |
| `lzdiff` | xz-utils | 4 | yes |  |
| `lzegrep` | xz-utils | 4 | yes |  |
| `lzfgrep` | xz-utils | 4 | yes |  |
| `lzgrep` | xz-utils | 4 | yes |  |
| `lzless` | xz-utils | 4 | yes |  |
| `lzma` | xz-utils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `lzmainfo` | xz-utils | 4 | yes |  |
| `lzmore` | xz-utils | 4 | yes |  |
| `Mail` | bsd-mailx * | 5 | no |  |
| `mail` | bsd-mailx * | 5 | no |  |
| `mailq` | exim4-daemon-light * | 4 | yes |  |
| `mailtest` | exim4-base * | 5 | no |  |
| `mailx` | bsd-mailx * | 5 | no |  |
| `man` | man-db | 4 | yes |  |
| `man-recode` | man-db | 1 | no |  |
| `mandb` | man-db | 1 | no |  |
| `manpath` | man-db | 4 | yes |  |
| `mapfile` | bash (built in) | 4 | yes |  |
| `mawk` | mawk | 5 | no | print > file writes; system() runs code |
| `mcookie` | util-linux | 4 | yes |  |
| `md5sum` | coreutils | 4 | yes |  |
| `mdig` | bind9-dnsutils | 4 | yes |  |
| `mkdir` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `mke2fs` | e2fsprogs | 1 | no | -n only simulates |
| `mkfifo` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `mkfs` | util-linux | 1 | no |  |
| `mkfs.bfs` | util-linux-extra | 1 | no |  |
| `mkfs.cramfs` | util-linux-extra | 1 | no |  |
| `mkfs.ext2` | e2fsprogs | 1 | no | -n only simulates |
| `mkfs.ext3` | e2fsprogs | 1 | no | -n only simulates |
| `mkfs.ext4` | e2fsprogs | 1 | no | -n only simulates |
| `mkfs.minix` | util-linux-extra | 1 | no |  |
| `mkhomedir_helper` | libpam-modules-bin | 1 | no |  |
| `mklost+found` | e2fsprogs | 1 | no |  |
| `mknod` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `mkswap` | util-linux | 1 | no |  |
| `mktemp` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `modinfo` | kmod | 4 | yes |  |
| `modprobe` | kmod | 3 | no | -n only simulates |
| `more` | util-linux | 4 | yes |  |
| `mount` | mount | 3 | no | without names it only lists |
| `mountpoint` | util-linux | 4 | yes |  |
| `mt` | cpio | 1 | no |  |
| `mt-gnu` | cpio | 1 | no |  |
| `mv` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo. Several names that have to do with each other are declined with -b and -u |
| `namei` | util-linux | 4 | yes |  |
| `nano` | nano | 5 | no | an editor: what changes is decided inside it |
| `nawk` | mawk | 5 | no | print > file writes; system() runs code |
| `nc` | netcat-traditional | 5 | no |  |
| `nc.traditional` | netcat-traditional | 5 | no |  |
| `neqn` | groff-base | 4 | yes |  |
| `netcat` | netcat-traditional | 5 | no |  |
| `networkctl` | systemd | 3 | no | status and list commands only read |
| `newaliases` | exim4-daemon-light * | 1 | no |  |
| `newgrp` | login | 5 | no |  |
| `newusers` | passwd | 1 | no |  |
| `nft` | nftables | 2 | no | -c only checks, but it may need root |
| `ngettext` | gettext-base | 4 | yes |  |
| `nice` | coreutils | 5 | no |  |
| `nisdomainname` | hostname | 1 | no | only with a new name |
| `nl` | coreutils | 4 | yes |  |
| `nohup` | coreutils | 5 | partly | only looks at the command behind it |
| `nologin` | login | 4 | yes |  |
| `normalizer` | python3-charset-normalizer | 1 | no |  |
| `nproc` | coreutils | 4 | yes |  |
| `nroff` | groff-base | 4 | yes |  |
| `nsenter` | util-linux | 5 | no |  |
| `nslookup` | bind9-dnsutils | 4 | yes |  |
| `nstat` | iproute2 | 4 | yes |  |
| `nsupdate` | bind9-dnsutils | 1 | no |  |
| `numfmt` | coreutils | 4 | yes |  |
| `od` | coreutils | 4 | yes |  |
| `openssl` | openssl | 1 | no | -out writes a file |
| `ownership` | dmidecode | 4 | yes |  |
| `pager` | util-linux | 4 | yes |  |
| `pam-auth-update` | libpam-runtime | 1 | no |  |
| `pam_getenv` | libpam-runtime | 4 | yes |  |
| `pam_namespace_helper` | libpam-modules-bin | 5 | no |  |
| `pam_timestamp_check` | libpam-modules-bin | 4 | yes |  |
| `partx` | util-linux | 1 | no | only -a, -d and -u |
| `passwd` | passwd | 1 | no |  |
| `paste` | coreutils | 4 | yes |  |
| `pathchk` | coreutils | 4 | yes |  |
| `pdb3` | python3 | 5 | no |  |
| `pdb3.13` | python3.13 | 5 | no |  |
| `peekfd` | psmisc * | 4 | yes |  |
| `perl` | perl-base | 5 | no | -i changes files; the code can be anything |
| `perl5.40-x86_64-linux-gnu` | libperl5.40 | 5 | no |  |
| `perl5.40.1` | perl-base | 5 | no |  |
| `perlbug` | perl | 5 | no |  |
| `perldoc` | perl | 4 | yes |  |
| `perlivp` | perl | 5 | no |  |
| `perlthanks` | perl | 5 | no |  |
| `pgrep` | procps | 4 | yes |  |
| `pic` | groff-base | 4 | yes |  |
| `pico` | nano | 5 | no | an editor: what changes is decided inside it |
| `piconv` | perl | 1 | no |  |
| `pidof` | sysvinit-utils | 4 | yes |  |
| `pidwait` | procps | 4 | yes |  |
| `ping` | iputils-ping | 4 | yes |  |
| `ping4` | iputils-ping | 4 | yes |  |
| `ping6` | iputils-ping | 4 | yes |  |
| `pinky` | coreutils | 4 | yes |  |
| `pipesz` | util-linux-extra | 1 | no |  |
| `pivot_root` | util-linux | 1 | no |  |
| `pkill` | procps | 3 | partly | only by name, -f and -x |
| `pl2pm` | perl | 1 | no |  |
| `pldd` | libc-bin | 4 | yes |  |
| `pmap` | procps | 4 | yes |  |
| `pod2html` | perl | 1 | no |  |
| `pod2man` | perl | 1 | no |  |
| `pod2text` | perl | 4 | yes |  |
| `pod2usage` | perl | 4 | yes |  |
| `podchecker` | perl | 4 | yes |  |
| `popd` | bash (built in) | 4 | yes | changes only this shell |
| `poweroff` | systemd-sysv | 3 | no | the whole machine |
| `pr` | coreutils | 4 | yes |  |
| `preconv` | groff-base | 4 | yes |  |
| `printenv` | coreutils | 4 | yes |  |
| `printf` | coreutils | 4 | yes |  |
| `prlimit` | util-linux | 3 | no | or runs a command with these settings |
| `prove` | perl | 5 | no |  |
| `prtstat` | psmisc * | 4 | yes |  |
| `ps` | procps | 4 | yes |  |
| `pslog` | psmisc * | 4 | yes |  |
| `pstree` | psmisc * | 4 | yes |  |
| `pstree.x11` | psmisc * | 4 | yes |  |
| `ptar` | perl | 1 | no |  |
| `ptardiff` | perl | 4 | yes |  |
| `ptargrep` | perl | 4 | yes |  |
| `ptx` | coreutils | 4 | yes |  |
| `pushd` | bash (built in) | 4 | yes | changes only this shell |
| `pwck` | passwd | 1 | no | -r only reads |
| `pwconv` | passwd | 1 | no |  |
| `pwd` | coreutils | 4 | yes |  |
| `pwdx` | procps | 4 | yes |  |
| `pwhistory_helper` | libpam-modules-bin | 4 | yes |  |
| `pwunconv` | passwd | 1 | no |  |
| `py3clean` | python3-minimal | 1 | no |  |
| `py3compile` | python3-minimal | 1 | no |  |
| `py3versions` | python3-minimal | 4 | yes |  |
| `pydoc3` | python3 | 4 | yes |  |
| `pydoc3.13` | python3.13 | 4 | yes |  |
| `pygettext3` | python3 | 1 | no |  |
| `pygettext3.13` | python3.13 | 1 | no |  |
| `python3` | python3-minimal | 5 | no |  |
| `python3.13` | python3.13-minimal | 5 | no |  |
| `querybts` | reportbug | 4 | yes |  |
| `rbash` | bash | 5 | no |  |
| `rdma` | iproute2 | 3 | no |  |
| `read` | bash (built in) | 4 | yes |  |
| `readarray` | bash (built in) | 4 | yes |  |
| `readlink` | coreutils | 4 | yes |  |
| `readonly` | bash (built in) | 4 | yes |  |
| `readprofile` | util-linux | 1 | no |  |
| `realpath` | coreutils | 4 | yes |  |
| `reboot` | systemd-sysv | 3 | no | the whole machine |
| `remove-shell` | debianutils | 1 | no |  |
| `rename.ul` | util-linux | 1 | no |  |
| `renice` | bsdutils | 3 | no |  |
| `reportbug` | reportbug | 5 | no |  |
| `reset` | ncurses-bin | 1 | no |  |
| `resize2fs` | e2fsprogs | 1 | no |  |
| `resizepart` | util-linux-extra | 1 | no |  |
| `return` | bash (built in) | 4 | yes |  |
| `rev` | util-linux | 4 | yes |  |
| `rgrep` | grep | 4 | yes |  |
| `rm` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo. -r on a folder you may not read is declined |
| `rmail` | exim4-daemon-light * | 5 | no |  |
| `rmdir` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo |
| `rmmod` | kmod | 3 | no |  |
| `rmt` | tar | 5 | no |  |
| `rmt-tar` | tar | 5 | no |  |
| `rnano` | nano | 5 | no | an editor: what changes is decided inside it |
| `routel` | iproute2 | 4 | yes |  |
| `rsmtp` | exim4-daemon-light * | 5 | no |  |
| `rtacct` | iproute2 | 4 | yes |  |
| `rtcwake` | util-linux | 1 | no |  |
| `rtmon` | iproute2 | 4 | yes |  |
| `rtstat` | iproute2 | 4 | yes |  |
| `run-parts` | debianutils | 5 | no |  |
| `run0` | systemd | 5 | partly | -g, -i, --machine and --property are declined |
| `runcon` | coreutils | 5 | no |  |
| `runlevel` | systemd-sysv | 4 | yes |  |
| `runq` | exim4-daemon-light * | 5 | no |  |
| `runuser` | util-linux | 5 | partly | -u is declined |
| `rview` | vim-tiny | 5 | no | an editor opened for reading |
| `savelog` | debianutils | 1 | no |  |
| `scp` | openssh-client | 1 | no | can replace files on both sides |
| `script` | bsdutils | 5 | no |  |
| `scriptlive` | bsdutils | 5 | no |  |
| `scriptreplay` | bsdutils | 5 | no |  |
| `sdiff` | diffutils | 1 | no | only -o writes a file |
| `sed` | sed | 1 | partly | every option; still to come with 0.6: root's shell. Scripts that run programs (e), read line by line (R) or come from a pipe are declined |
| `select-editor` | sensible-utils | 1 | no |  |
| `sendmail` | exim4-daemon-light * | 5 | no |  |
| `sensible-browser` | sensible-utils | 5 | no |  |
| `sensible-editor` | sensible-utils | 5 | no |  |
| `sensible-pager` | sensible-utils | 4 | yes |  |
| `sensible-terminal` | sensible-utils | 5 | no |  |
| `seq` | coreutils | 4 | yes |  |
| `service` | init-system-helpers | 3 | no |  |
| `set` | bash (built in) | 4 | yes | changes only this shell |
| `setarch` | util-linux | 5 | no |  |
| `setcap` | libcap2-bin | 1 | no |  |
| `setpci` | pciutils | 1 | no |  |
| `setpriv` | util-linux | 5 | no |  |
| `setsid` | util-linux | 5 | no |  |
| `setterm` | util-linux | 1 | no |  |
| `sfdisk` | fdisk | 1 | no | -l and -d only read; --no-act only simulates |
| `sftp` | openssh-client | 1 | no | asks for each step; -b reads a list |
| `sg` | login | 5 | no |  |
| `sh` | dash | 5 | partly | sh -c is looked into, unless bash may read it in another way |
| `sha1sum` | coreutils | 4 | yes |  |
| `sha224sum` | coreutils | 4 | yes |  |
| `sha256sum` | coreutils | 4 | yes |  |
| `sha384sum` | coreutils | 4 | yes |  |
| `sha512sum` | coreutils | 4 | yes |  |
| `shadowconfig` | passwd | 1 | no |  |
| `shasum` | perl | 4 | yes |  |
| `shift` | bash (built in) | 4 | yes |  |
| `shopt` | bash (built in) | 4 | yes | changes only this shell |
| `shred` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo. --random-source with a normal file is declined |
| `shuf` | coreutils | 1 | no | only -o writes a file |
| `shutdown` | systemd-sysv | 3 | no | the whole machine |
| `skill` | procps | 3 | no |  |
| `slabtop` | procps | 4 | yes |  |
| `sleep` | coreutils | 4 | yes |  |
| `snice` | procps | 3 | no |  |
| `soelim` | groff-base | 4 | yes |  |
| `sort` | coreutils | 1 | no | only -o writes a file |
| `source` | bash (built in) | 5 | no | makes later parts of the line "no preview" |
| `splain` | perl | 4 | yes |  |
| `split` | coreutils | 1 | no |  |
| `sqv` | sqv | 4 | yes |  |
| `ss` | iproute2 | 4 | yes |  |
| `ssh` | openssh-client | 5 | no | the command behind it runs on another computer |
| `ssh-add` | openssh-client | 1 | no |  |
| `ssh-agent` | openssh-client | 5 | no |  |
| `ssh-argv0` | openssh-client | 5 | no |  |
| `ssh-copy-id` | openssh-client | 1 | no |  |
| `ssh-keygen` | openssh-client | 1 | no | can replace a key |
| `ssh-keyscan` | openssh-client | 4 | yes |  |
| `start-stop-daemon` | dpkg | 5 | no |  |
| `stat` | coreutils | 4 | yes |  |
| `stdbuf` | coreutils | 5 | no |  |
| `streamzip` | perl | 4 | yes |  |
| `stty` | coreutils | 1 | no |  |
| `su` | util-linux | 5 | partly | -m, -p, -g, -G and -w are declined |
| `sulogin` | util-linux | 5 | no |  |
| `sum` | coreutils | 4 | yes |  |
| `suspend` | bash (built in) | 4 | yes |  |
| `swaplabel` | util-linux | 1 | no |  |
| `swapoff` | mount | 3 | no |  |
| `swapon` | mount | 3 | no | --show only lists |
| `switch_root` | util-linux | 5 | no |  |
| `sync` | coreutils | 4 | yes |  |
| `sysctl` | procps | 1 | no | only -w, -p and name=value |
| `syslog2eximlog` | exim4-base * | 1 | no |  |
| `systemctl` | systemd | 3 | no | status, show and list commands only read |
| `systemd-ac-power` | systemd | 4 | yes |  |
| `systemd-analyze` | systemd | 4 | yes |  |
| `systemd-ask-password` | systemd | 4 | yes |  |
| `systemd-cat` | systemd | 5 | no |  |
| `systemd-cgls` | systemd | 4 | yes |  |
| `systemd-cgtop` | systemd | 4 | yes |  |
| `systemd-confext` | systemd | 1 | no |  |
| `systemd-creds` | systemd | 1 | no |  |
| `systemd-cryptenroll` | systemd-cryptsetup * | 1 | no |  |
| `systemd-cryptsetup` | systemd-cryptsetup * | 3 | no |  |
| `systemd-delta` | systemd | 4 | yes |  |
| `systemd-detect-virt` | systemd | 4 | yes |  |
| `systemd-escape` | systemd | 4 | yes |  |
| `systemd-firstboot` | systemd | 1 | no |  |
| `systemd-hwdb` | udev | 1 | no |  |
| `systemd-id128` | systemd | 4 | yes |  |
| `systemd-inhibit` | systemd | 5 | no |  |
| `systemd-machine-id-setup` | systemd | 1 | no |  |
| `systemd-mount` | systemd | 3 | no |  |
| `systemd-notify` | systemd | 1 | no |  |
| `systemd-path` | systemd | 4 | yes |  |
| `systemd-run` | systemd | 5 | no |  |
| `systemd-socket-activate` | systemd | 5 | no |  |
| `systemd-stdio-bridge` | systemd | 5 | no |  |
| `systemd-sysext` | systemd | 1 | no |  |
| `systemd-sysusers` | systemd | 1 | no |  |
| `systemd-tmpfiles` | systemd | 1 | no |  |
| `systemd-tty-ask-password-agent` | systemd | 5 | no |  |
| `systemd-umount` | systemd | 3 | no |  |
| `systemd-vpick` | systemd | 4 | yes |  |
| `tabs` | ncurses-bin | 1 | no |  |
| `tac` | coreutils | 4 | yes |  |
| `tail` | coreutils | 4 | yes |  |
| `tar` | tar | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like; archives in several parts, -g when unpacking, -K and --same-owner are declined |
| `tarcat` | tar | 4 | yes |  |
| `taskset` | util-linux | 3 | no | or runs a command with these settings |
| `tbl` | groff-base | 4 | yes |  |
| `tc` | iproute2 | 3 | no |  |
| `tcptraceroute` | traceroute | 4 | yes |  |
| `tcptraceroute.db` | traceroute | 4 | yes |  |
| `tee` | coreutils | 1 | partly |  |
| `telinit` | systemd-sysv | 3 | no | the whole machine |
| `telnet` | inetutils-telnet | 5 | no |  |
| `tempfile` | debianutils | 1 | no |  |
| `test` | coreutils | 4 | yes |  |
| `tic` | ncurses-bin | 1 | no |  |
| `timedatectl` | systemd | 1 | no | only the set commands |
| `timeout` | coreutils | 5 | no |  |
| `times` | bash (built in) | 4 | yes |  |
| `tipc` | iproute2 | 3 | no |  |
| `tload` | procps | 4 | yes |  |
| `toe` | ncurses-bin | 4 | yes |  |
| `top` | procps | 4 | yes |  |
| `touch` | coreutils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `tput` | ncurses-bin | 4 | yes |  |
| `tr` | coreutils | 4 | yes |  |
| `traceproto` | traceroute | 4 | yes |  |
| `traceproto.db` | traceroute | 4 | yes |  |
| `traceroute` | traceroute | 4 | yes |  |
| `traceroute-nanog` | traceroute | 4 | yes |  |
| `traceroute.db` | traceroute | 4 | yes |  |
| `traceroute6` | traceroute | 4 | yes |  |
| `traceroute6.db` | traceroute | 4 | yes |  |
| `trap` | bash (built in) | 4 | yes | changes only this shell |
| `troff` | groff-base | 4 | yes |  |
| `true` | coreutils | 4 | yes |  |
| `truncate` | coreutils | 1 | partly | every option but -o; still to come with 0.6: behind sudo -u and the like |
| `tset` | ncurses-bin | 1 | no |  |
| `tsort` | coreutils | 4 | yes |  |
| `tty` | coreutils | 4 | yes |  |
| `tune2fs` | e2fsprogs | 1 | no | -l only reads |
| `type` | bash (built in) | 4 | yes |  |
| `typeset` | bash (built in) | 4 | yes |  |
| `tzselect` | libc-bin | 4 | yes |  |
| `ucf` | ucf | 1 | no |  |
| `ucfq` | ucf | 4 | yes |  |
| `ucfr` | ucf | 1 | no |  |
| `uclampset` | util-linux | 3 | no | or runs a command with these settings |
| `udevadm` | udev | 3 | no | info and monitor only read |
| `ul` | bsdextrautils | 4 | yes |  |
| `ulimit` | bash (built in) | 4 | yes | changes only this shell |
| `umask` | bash (built in) | 4 | yes | changes only this shell |
| `umount` | mount | 3 | no |  |
| `unalias` | bash (built in) | 4 | yes | changes only this shell |
| `uname` | coreutils | 4 | yes |  |
| `uncompress` | gzip | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `unexpand` | coreutils | 4 | yes |  |
| `uniq` | coreutils | 1 | no | a second name is the output file |
| `unix_chkpwd` | libpam-modules-bin | 4 | yes |  |
| `unix_update` | libpam-modules-bin | 1 | no |  |
| `unlink` | coreutils | 1 | partly | every option; not yet checked in root's shell and behind sudo |
| `unlzma` | xz-utils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `unset` | bash (built in) | 4 | yes | changes only this shell |
| `unshare` | util-linux | 5 | no |  |
| `unxz` | xz-utils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `update-alternatives` | dpkg | 1 | no |  |
| `update-ca-certificates` | ca-certificates | 1 | no |  |
| `update-exim4.conf` | exim4-config * | 1 | no |  |
| `update-exim4.conf.template` | exim4-config * | 1 | no |  |
| `update-locale` | locales | 1 | no |  |
| `update-passwd` | base-passwd | 1 | no |  |
| `update-pciids` | pciutils | 1 | no |  |
| `update-rc.d` | init-system-helpers | 1 | no |  |
| `update-shells` | debianutils | 1 | no |  |
| `uptime` | procps | 4 | yes |  |
| `useradd` | passwd | 1 | no |  |
| `userdel` | passwd | 1 | no |  |
| `usermod` | passwd | 1 | no |  |
| `users` | coreutils | 4 | yes |  |
| `validlocale` | locales | 4 | yes |  |
| `varlinkctl` | systemd | 5 | no |  |
| `vdir` | coreutils | 4 | yes |  |
| `vdpa` | iproute2 | 3 | no |  |
| `vi` | vim-tiny | 5 | no | an editor: what changes is decided inside it |
| `view` | vim-tiny | 5 | no | an editor opened for reading; it can still write |
| `vigr` | passwd | 1 | no |  |
| `vim.tiny` | vim-tiny | 5 | no | an editor: what changes is decided inside it |
| `vipw` | passwd | 1 | no |  |
| `vmstat` | procps | 4 | yes |  |
| `vpddecode` | dmidecode | 4 | yes |  |
| `w` | procps | 4 | yes |  |
| `wait` | bash (built in) | 4 | yes |  |
| `waitpid` | util-linux-extra | 4 | yes |  |
| `wall` | bsdutils | 4 | yes |  |
| `watch` | procps | 5 | no |  |
| `wc` | coreutils | 4 | yes |  |
| `wdctl` | util-linux | 4 | yes |  |
| `wget` | wget | 5 | no | writes the file it downloads, named by the address or by -O |
| `whatis` | man-db | 4 | yes |  |
| `whereis` | util-linux | 4 | yes |  |
| `which` | debianutils | 4 | yes |  |
| `which.debianutils` | debianutils | 4 | yes |  |
| `whiptail` | whiptail | 4 | yes |  |
| `who` | coreutils | 4 | yes |  |
| `whoami` | coreutils | 4 | yes |  |
| `wipefs` | util-linux | 1 | no |  |
| `wtmpdb` | wtmpdb | 1 | no |  |
| `x86_64` | util-linux | 5 | no |  |
| `xargs` | findutils | 5 | no | the command behind it can be read, the names only when it runs |
| `xauth` | xauth * | 1 | no |  |
| `xsubpp` | perl | 1 | no |  |
| `xxd` | xxd * | 1 | no | a second name is the output file |
| `xz` | xz-utils | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `xzcat` | xz-utils | 4 | yes |  |
| `xzcmp` | xz-utils | 4 | yes |  |
| `xzdiff` | xz-utils | 4 | yes |  |
| `xzegrep` | xz-utils | 4 | yes |  |
| `xzfgrep` | xz-utils | 4 | yes |  |
| `xzgrep` | xz-utils | 4 | yes |  |
| `xzless` | xz-utils | 4 | yes |  |
| `xzmore` | xz-utils | 4 | yes |  |
| `yes` | coreutils | 4 | yes |  |
| `ypdomainname` | hostname | 1 | no | only with a new name |
| `zcat` | gzip | 4 | yes |  |
| `zcmp` | gzip | 4 | yes |  |
| `zdiff` | gzip | 4 | yes |  |
| `zdump` | libc-bin | 4 | yes |  |
| `zegrep` | gzip | 4 | yes |  |
| `zfgrep` | gzip | 4 | yes |  |
| `zforce` | gzip | 1 | no |  |
| `zgrep` | gzip | 4 | yes |  |
| `zic` | libc-bin | 1 | no |  |
| `zipdetails` | perl | 4 | yes |  |
| `zless` | gzip | 4 | yes |  |
| `zmore` | gzip | 4 | yes |  |
| `znew` | gzip | 1 | no |  |
| `zramctl` | util-linux | 1 | no | only with a size, -f or -r |

<!-- end -->

## Not installed by default, but named in the roadmap or part of a family it names

<!-- made by make lists: more -->

40 commands: 2 yes, 7 partly, 31 no.

| Command | Package | Kind | Today | Note |
|---|---|---|---|---|
| `7z` | 7zip | 1 | no |  |
| `cargo` | cargo | 5 | no | building runs build.rs |
| `createdb` | postgresql-client-common | 3 | no |  |
| `curl` | curl | 5 | no | -o and -O write a file; piped into a shell it runs code |
| `doas` | opendoas | 5 | yes |  |
| `docker` | docker-cli | 3 | no | run, exec and build run other code |
| `dropdb` | postgresql-client-common | 3 | no |  |
| `git` | git | 1 | partly | clean, reset --hard, checkout --, restore and branch -D |
| `grub-install` | grub2-common | 1 | no |  |
| `ip6tables` | iptables | 3 | no |  |
| `iptables` | iptables | 3 | no |  |
| `make` | make | 5 | no | even make -n can run parts of the Makefile |
| `mariadb` | mariadb-client-core | 5 | no | mysql is the same program |
| `mkfs.btrfs` | btrfs-progs | 1 | no |  |
| `mkfs.vfat` | dosfstools | 1 | no |  |
| `mkfs.xfs` | xfsprogs | 1 | no |  |
| `mysql` | mariadb-client | 5 | no |  |
| `npm` | npm | 5 | no | installing can run the package's own code |
| `parted` | parted | 1 | no |  |
| `patch` | patch | 2 | no | --dry-run changes nothing |
| `pip` | python3-pip | 5 | no | installing can run the package's own code |
| `pkexec` | pkexec | 5 | yes |  |
| `podman` | podman | 3 | no | run, exec and build run other code |
| `psql` | postgresql-client-common | 5 | no | with -c, the statement is in the command |
| `python` | python3 | 5 | no | on Debian the name is python3; python comes from python-is-python3 |
| `redis-cli` | redis-tools | 5 | no | FLUSHALL and DEL lose data |
| `rsync` | rsync | 2 | no | --dry-run changes nothing, but a remote side needs the network |
| `sqlite3` | sqlite3 | 5 | no | a statement on the command line can be read |
| `sudo` | sudo | 5 | partly | -b, -D, -g, -P, -R, -r, -t, -T and -U are declined |
| `sudoedit` | sudo | 5 | no |  |
| `ufw` | ufw | 2 | no | has --dry-run |
| `unzip` | unzip | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like; archives with a password, -M, -B, -L, -U, -: and -^ are declined |
| `unzstd` | zstd | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like |
| `update-grub` | grub2-common | 1 | no |  |
| `update-initramfs` | initramfs-tools | 1 | no |  |
| `vim` | vim | 5 | no | an editor: what changes is decided inside it |
| `visudo` | sudo | 5 | no |  |
| `zip` | zip | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like; -F, -A, -J, -U, -FS, -@, -s, -lf, -o and -TT are declined |
| `zstd` | zstd | 1 | partly | every option; still to come with 0.6: behind sudo -u and the like; --filelist, --rm with -c and a few more are declined |
| `zstdmt` | zstd | 1 | partly | as zstd, with all cores |

<!-- end -->
