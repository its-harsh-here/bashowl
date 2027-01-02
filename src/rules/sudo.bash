# sudo: runs a command as root, or as another user. What it runs is previewed with the rights that user has
# kind: 5
# options: -A, -B, -C 5, -E, -e, -H, -i, -K, -k, -l, -N, -n, -p x, -S, -s, -u root, -V, -v, --askpass, --bell, --close-from=5, --edit, --help, --list, --login, --no-update,
#     --non-interactive, --preserve-env, --preserve-env=x, --prompt=x, --remove-timestamp, --reset-timestamp, --set-home, --shell, --stdin, --user=root, --user root, --validate, --version
# declined: -b, -D /tmp, -g root, -P, -R /tmp, -r x, -T 5, -t x, --background, --chdir=/tmp, --chroot=/tmp, --command-timeout=5, --group=root, --host=x, --preserve-groups, --role=x, --type=x
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ sudo mkdir /new-folder
#   creates 1 folder: /new-folder
#   $ sudo rm a.log
#   deletes 1 file (10 B): a.log
#   $ sudo -u root rm a.log && rm b.log
#   deletes 2 files (21 B): a.log  b.log
#   each part is judged on your files as they are now
#   $ sudo -u nosuchuser rm a.log
#   there is no user nosuchuser
#   $ sudo -i
#   opens a shell as root, and what you type in there decides what changes
#   $ sudo -i mkdir /new-folder
#   creates 1 folder: /new-folder
#   sudo runs this in /root
#   $ sudo -i rm a.log
#   no preview: sudo runs this in /root, and you may not look in there
#   $ sudo bash -c 'cd old && rm *; echo hi > new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ sudo cp a.log /root/x
#   no preview: you may not look inside /root
#   $ sudo echo hi > /etc/new
#   you may not write to /etc/new, and sudo does not cover the > part, so echo will not run
#   $ sudo export x=1; rm *.log
#   deletes 2 files (21 B): a.log  b.log
#   export is built into bash, so sudo cannot run it
#   $ sudo -b rm a.log
#   no preview: sudo -b is not covered yet
#   $ sudo ls
#   $ sudo -k

_owl_sudo() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  _owl_lead +ABbC:D:EeHhiKklNnPp:R:r:ST:t:U:u:g:sVv 'askpass/A background/b bell/B close-from/C: chdir/D: preserve-env/E:: edit/e group/g: set-home/H host/h: login/i remove-timestamp/K reset-timestamp/k
    list/l non-interactive/n no-update/N preserve-groups/P prompt/p: chroot/R: role/r: stdin/S shell/s type/t: command-timeout/T: other-user/U: user/u: validate/v' || { _owl_ended; return; }
  [[ $opts == *[KVvl]* ]] && { ended=unknown rest=(); return 0; }        # these only ask, or forget the password
  [[ $opts == *h* ]] && { (( ${#rest[@]} )) || { ended=ok; return 0; }; why="sudo -h is not covered yet"; return 1; }
  [[ $opts == *e* ]] && { _owl_ended "opens an editor, and what you do in there decides what changes"; return; }
  w=${opts//[!bDgPRrtTU]/}; [[ $w ]] && { why="sudo -${w:0:1} is not covered yet"; return 1; }
  user=${val[u]-root}; [[ $given != *' SHELL '* ]] || { why="SHELL is set just for this command"; return 1; }
  [[ $opts == *s* && ${SHELL@a} == *x* ]] && via=$SHELL; [[ $opts == *i* ]] && via=login
  if [[ $opts == *s* && ! $via ]]; then _owl_user "#$base_me" || return; via=$shell; fi
  [[ $opts == *E* ]] && fresh=2
  return 0
}

# ---- What sudo shares with doas, su, runuser, pkexec and run0 ----

_owl_user() { # name : looks the user up in /etc/passwd, into uid, home and shell, and its groups into gids. # starts a number
  local u id g h s l m from=; uid=
  while IFS=: read -r u _ id g _ h s; do [[ $u == "$1" || "#$id" == "$1" ]] && { uid=$id gids=$g home=$h shell=$s login=$u; break; }; done </etc/passwd
  if [[ ! $uid ]]; then
    while read -r l from; do [[ $l == passwd: ]] && break; from=files; done 2>/dev/null </etc/nsswitch.conf
    [[ ${from:-files} =~ ^(files|systemd|[[:space:]])*(#.*)?$ && $1 != '#'* ]] || { why="$1 is not in /etc/passwd, and bashowl does not ask anywhere else"; return 1; }
    _owl_fails "there is no user ${1:-with an empty name}"; return 1
  fi
  while IFS=: read -r _ _ l m; do [[ ,$m, == *",$login,"* && $l != "$gids" ]] && gids+=" $l"; done </etc/group
  return 0
}
_owl_lead() { # SHORT LONG : takes the options of a wrapper off the front of rest. They end at the first word that is none
  local lead=() hungry=
  while (( ${#rest[@]} )); do
    _owl_expand "${rest[0]}" || return
    if (( ${#reply[@]} != 1 )); then rest=("${reply[@]@Q}" "${rest[@]:1}"); continue; fi
    [[ $hungry || ${reply[0]} == -?* ]] || break
    lead+=("${reply[0]}") rest=("${rest[@]:1}"); [[ ! $hungry && ${reply[0]} == -- ]] && { dashed=1; break; }
    hungry=; _owl_options "$1" "$2" "${lead[@]}" || [[ $hungry ]] || return
  done
  [[ ! $hungry ]] || { _owl_fails "$outside stops with an error: ${lead[-1]} needs a word after it"; return 1; }
}
# Works out who a command runs as behind sudo and its relatives, in which folder, and with which variables. rest gets the command, or code and
# shell the text that a shell there would run. When there is nothing behind it, ended says how it ends.
_owl_wrapper() { # words...
  local name=$outside opts= w user=root via= fresh=1 uid gids args=() cmd=$outside; local -A val=(); rest=("${@:2}"); ended=
  _owl_load "$name" && "_owl_$name" || return
  [[ ! $ended ]] || return 0
  _owl_user "$user" || { _owl_ended; return; }
  (( ${#rest[@]} )) || [[ $code ]] || { [[ $name == sudo && ! $via || $name == doas && $opts != *s* ]] && { ended=fail goes=; return 0; }; [[ $via == login && ${shell##*/} == @(nologin|false) ]] && { _owl_fails "$login has no shell, so this will refuse"; _owl_ended; return; }; _owl_ended "opens a shell as $login, and what you type in there decides what changes"; return; }
  if [[ $via && $via != su ]]; then                                        # sudo -i and sudo -s give the words to a shell, and only $ keeps its meaning
    if [[ $via == login ]]; then goes=home; [[ ${shell##*/} != @(nologin|false) ]] || { _owl_fails "$login has no shell, so this will refuse"; _owl_ended; return; } else shell=$via; fi
    _owl_all "${rest[@]}" || return; rest=(); (( ${#reply[@]} <= 1500 )) || { why="more than 1500 names are too many here"; return 1; }
    for w in "${reply[@]}"; do [[ $w == *$'\n'* ]] && { why="a name with a line break is not covered here"; return 1; }; printf -v w %q "$w"; code+="${code:+ }$w"; done
    [[ $code == *'$'* ]] && { why="sudo -i and -s read a \$ once more, and that is not covered yet"; return 1; }
  fi
  [[ $goes == home ]] && goes=$home
  [[ $fresh ]] && scrub=$name; [[ $fresh == 2 ]] && home=; wrapped=
  (( uid == me )) || wrapped=$name
  if (( uid == 0 )); then [[ ! $root ]] && (( me == 0 && EUID == 0 )) || behind=$name; me=0 as= root=1 login=root
  elif (( uid == EUID )); then me=$EUID as= root=
  else me=$uid as=$gids root= behind=$name; fi
  if (( uid )); then masked='?'
  elif [[ $name == run0 ]]; then masked=022
  elif [[ $name == sudo ]]; then masked=${masked:-22}
  elif [[ $masked != @(022|'?') ]]; then masked=mine; fi
  return 0
}
_owl_ended() { rest=() code= goes=; [[ $why ]] && return 1; [[ $1 ]] && { _owl_blind "$1"; last=unknown; }; ended=${last:-unknown}; return 0; }
_owl_go() { # the command behind a wrapper starts in the folder goes, but the names on the line are still read in this one
  local w; if [[ $as && $outside == run0 ]]; then                         # which goes there by its full path, as that user
    [[ $goes == /* ]] || goes=$(builtin pwd -P)/$goes
    _owl_may x "$goes" || { [[ $why ]] || _owl_fails "$login may not open ${goes%/.}, so run0 cannot start there"; _owl_ended; return; }
  fi
  [[ -e $goes && $goes -ef . ]] && return
  _owl_all "${rest[@]}" || return; rest=("${reply[@]@Q}"); note+=("$outside runs this in $goes")
  if [[ -x $goes && -r $goes ]] && _owl_may x "$goes"; then from=$PWD; builtin cd -- "$goes" && return; fi
  from= lost="$outside runs this in $goes"; return 0
}
_owl_lost() { # words... : the command starts in a folder we can't see. Then only full paths are sure
  local w first=$cmd sure=; [[ $lost ]] || return
  [[ $first == @(kill|killall|pkill) ]] && return 1                        # these don't care about folders
  for w in "$@"; do
    [[ $w == /* ]] && sure=1; [[ $w == @(/*|-+([a-zA-Z])|--+([a-z-])) ]] && continue
    [[ $first == @(chmod|chown|chgrp) && $w != */* ]] && { first=; continue; }
    sure=; break
  done
  [[ $sure && $first != @(tar|git) ]] && return 1                          # without a name, find and the like look at the folder they are in
  why="$lost, and you may not look in there"
}
_owl_unsure_names() { # behind sudo, a file that seems new may be there already, in a folder you may not look inside
  local p d; local -A seen=()
  for p in "${make[@]:n[2]}" "${moved[@]:n[4]}" "${back[@]:n[7]}"; do
    d=.; [[ $p == */* ]] && d=${p%/*}; [[ ${seen[$d/]} ]] && continue; seen[$d/]=1; [[ -e $p || -L $p ]] || { _owl_hidden "$p" && return; }
  done
}
