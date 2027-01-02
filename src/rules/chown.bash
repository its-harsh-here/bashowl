# chown: gives files another owner or group
# kind: 1
# options: -R, -c, -v, -f, -h, -H, -L, -P, --recursive, --changes, --verbose, --silent, --quiet, --dereference, --no-dereference,
#     --from=:5, --preserve-root, --no-preserve-root, --reference=b.log
# declined: --from=1 --from=2
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; echo 1 > old/c.log; ln -s ../b.log old/link.log; ln -s a.log link; ln -s nowhere lost; echo x > 'my file'; cp a.log tool; chmod 4755 tool; chmod 0 closed; mkdir own; echo x > own/tool; chmod 2755 own own/tool
# examples:
#   $ chown 1 a.log
#   only root may give files to someone else, so chown will refuse
#   $ sudo chown 1 a.log
#   changes the owner of 1 file (10 B): a.log
#   $ sudo chown 1:1 a.log b.log ./a.log
#   changes the owner and group of 2 files (21 B): a.log  b.log
#   $ sudo chown :1 link
#   changes the group of 1 file (10 B): a.log
#   $ sudo chown -h 1 link
#   changes the owner of 1 file (5 B): link
#   $ sudo chown -R 1 old
#   changes the owner of 2 files and 1 folder (10 B): old  old/link.log  old/c.log
#   $ sudo chown -R -H 1 old
#   no preview: old/link.log is a link, and -H changes the file behind it
#   $ sudo chown -R -L 1 old
#   changes the owner of 2 files and 1 folder (13 B): old  old/link.log  old/c.log
#   $ sudo chown 1 tool
#   tool will no longer run with the rights of its owner or group
#   changes the owner of 1 file (10 B): tool
#   $ chown -R --reference=own own
#   own/tool will no longer run with the rights of its owner or group
#   changes permissions on 1 file (2 B): own/tool
#   $ sudo chown 1. a.log
#   no preview: write 1:, with a : instead of the dot
#   $ sudo chown --from=1 2 a.log
#   $ chown : a.log
#   $ chown 1x a.log
#   there is no user 1x
#   $ chown 1: a.log
#   1: needs a group after the :, so chown will refuse
#   $ chown --reference=b.log a.log
#   $ chown 1 nofile
#   nofile does not exist
#   $ chown 1 *.txt
#   nothing matches *.txt
#   $ chown 1 lost
#   lost is a broken link, so chown cannot change it
#   $ sudo chown 1 "my file"
#   changes the owner of 1 file (2 B): my file
#   $ chown 1 closed/x
#   no preview: you may not look inside closed
#   $ chown 1 /etc/passwd
#   /etc/passwd belongs to someone else, so chown will refuse it

# The number of a user or group, into id, and a user's own group into login. Reads only the files in /etc: asking further could need the network.
_owl_id() { # passwd or group, name or number
  local l _ from=; id= login=
  if [[ $2 != +* ]]; then
    while IFS=: read -r l _ id login _; do [[ $l == "$2" ]] && return; done < "/etc/$1"
    while read -r l from; do [[ $l == "$1:" ]] && break; from=files; done 2>/dev/null </etc/nsswitch.conf
    [[ ${from:-files} =~ ^files[[:space:]]*(#.*)?$ || $2 == [0-9]* ]] || { why="$2 is not in /etc/$1, and bashowl does not ask anywhere else"; return 1; }
  fi
  id= login=
  [[ $2 =~ ^\+?0*([0-9]{1,10})$ ]] && (( BASH_REMATCH[1] < 4294967295 )) && { id=${BASH_REMATCH[1]}; return; }
  _owl_fails "there is no $([[ $1 == group ]] && echo group || echo user) ${2:-with an empty name}"; return 1
}
# OWNER:GROUP, either may be missing : their numbers into uid and gid
_owl_owner() {
  local id login a=${1%%:*} b=; uid= gid=; [[ $1 == *:* ]] && b=${1#*:}
  if [[ $a ]]; then
    if [[ $1 != *:* && $a == ?*.* ]] && ! while IFS=: read -r id login; do [[ $id == "$a" ]] && break; done </etc/passwd; then why="write ${a%%.*}:${a#*.}, with a : instead of the dot"; return 1; fi
    _owl_id passwd "$a" || return; uid=$id
    if [[ $1 == *: ]]; then [[ $login ]] || { _owl_fails "$1 needs a group after the :, so $cmd will refuse"; return 1; }; gid=$login; fi
  fi
  [[ ! $b ]] || { _owl_id group "$b" && gid=$id; }
}

_owl_chown_one() {
  local nu ng drop=
  if [[ $rec && $t == d ]] && ! { [[ -r $p && -x $p ]] && _owl_may rx "$p"; }; then
    if (( ! me )) && ! { (( me == EUID )) && _owl_weak; }; then more=1
    elif _owl_may rx "$p"; then more=1
    else
      skip=$p; if _owl_may r "$p"; then _owl_empty "$p" || _owl_fails "you may not look inside $p"; else _owl_fails "you may not look inside $p"; return; fi
    fi
  fi
  [[ $link && $opts == *h* ]] && { why="$p is a link, and -h with -$follow is not covered yet"; return; }
  [[ ${been[$ino]} ]] && return
  if [[ $t == l && $opts != *h* && ! ( $rec && $follow == P ) ]]; then
    if [[ -e $p ]]; then why="$p is a link, and -H changes the file behind it"; else _owl_fails "$p is a broken link, so $cmd cannot change it"; fi; return
  fi
  [[ $from ]] && { [[ $from_u && $u != "$from_u" || $from_g && $g != "$from_g" ]] && return; }
  been[$ino]=1 nu=${uid:-$u} ng=${gid:-$g}
  [[ $t != [dl] ]] && (( m & 04000 || (m & 02010) == 02010 )) && drop=1     # Linux then takes these bits away, even when the owner stays the same
  if (( g == 65534 && u != 65534 )) && _owl_weak; then why="this container may not know the group of $p"; return; fi
  if (( u != me )) && ! _owl_holds "$p" "$u"; then [[ $why ]] && return; [[ $uid$gid || $drop ]] && { (( theirs++ )) || their=$p; }; return; fi
  if (( me )); then
    [[ $nu == "$u" ]] || { (( gives++ )) || note+=("only root may give files to someone else, so $cmd will refuse"); last=fail; return; }
    [[ $ng == "$g" ]] || _owl_member "$ng" || { (( gives++ )) || note+=("you are not in that group, so $cmd will refuse"); last=fail; return; }
    [[ $t != [dl] && ! $drop ]] && (( m & 02000 )) && ! _owl_member "$g" && { why="$p belongs to a group you are not in"; return; }
  fi
  [[ $nu != "$u" || $ng != "$g" || $drop ]] || { [[ $link || $t != f ]] || like[$sig]=-; return; }   # a folder keeps its setgid bit, a file with the same mode doesn't
  _owl_stuck && return
  _owl_shows; chg+=("$show")
  if [[ $nu == "$u" && $ng == "$g" ]]; then what='permissions on'
  elif [[ $nu == "$u" ]]; then what='the group of'; elif [[ $ng == "$g" ]]; then what='the owner of'; else what='the owner and group of'; fi
  _owl_mark; [[ $link || $drop || $t != f ]] || like[$sig]=$what
  [[ $drop ]] && { (( dropped++ )) || drops=$show; }
}

_owl_change_owner() { # for chown, and for chgrp with group set
  _owl_load chmod || return; needs=checked
  local w opts uid= gid= from= from_u= from_g= rec= follow=P groups= theirs=0 their= gives=0 dropped=0 drops=
  local -A val=()
  _owl_all "$@" && _owl_options cvfhRHLP "recursive/R changes/c verbose/v silent/f quiet/f dereference/D no-dereference/h preserve-root/p no-preserve-root/n reference/r: from/F:" "${reply[@]}" || return
  _owl_twice F && return
  if [[ $group && $opts == *F* && $(LC_ALL=C command chgrp --help 2>/dev/null) != *--from=* ]]; then
    _owl_fails "the chgrp on this computer is too old for --from"; return
  fi
  if [[ $opts == *r* ]]; then
    w=${val[r]}; [[ -e $w ]] || { _owl_missing "$w"; return; }
    [[ $group ]] || uid=$(stat -L -c %u -- "$w"); gid=$(stat -L -c %g -- "$w")
  else
    (( ${#args[@]} > 1 )) || { last=fail; return; }
    if [[ ! $group ]]; then _owl_owner "${args[0]}" || return
    elif [[ ${args[0]} ]]; then local id login; _owl_id group "${args[0]}" || return; gid=$id; fi
    args=("${args[@]:1}")
  fi
  (( ${#args[@]} )) || { last=fail; return; }
  if [[ $opts == *F* ]]; then
    from_u=$uid from_g=$gid; _owl_owner "${val[F]}" || return
    from=1 w=$uid uid=$from_u from_u=$w w=$gid gid=$from_g from_g=$w
  fi
  w=${opts//[!hD]/}; w=${w: -1}; opts=${opts//[hD]/}$w; w=${opts//[!HLP]/}
  if [[ $opts == *R* ]]; then
    rec=-noleaf follow=${w: -1}; follow=${follow:-P}
    [[ $follow == P && $opts == *D* ]] && { _owl_fails "$cmd -R --dereference needs -H or -L"; return; }
    w=${opts//[!pn]/}; [[ ${w: -1} == p ]] && for w in "${args[@]}"; do [[ $w -ef / ]] && { why="--preserve-root with / is not covered yet"; return; }; done
  elif [[ $opts != *h* ]]; then follow=H; fi
  if [[ $uid$gid ]] && _owl_weak && [[ $confined == ids ]]; then           # root can't give files to somebody the container doesn't know
    [[ ! $uid ]] || _owl_known uid "$uid" || (( $? == 2 )) || { _owl_fails "this container has no user with the number $uid, so $cmd will refuse"; last=maybe; return; }
    [[ ! $gid ]] || _owl_known gid "$gid" || (( $? == 2 )) || { _owl_fails "this container has no group with the number $gid, so $cmd will refuse"; last=maybe; return; }
  fi
  _owl_enough; _owl_walk _owl_chown_one "${args[@]}"; [[ $why ]] && return
  _owl_others
  _owl_dropped
}
_owl_chown() { local group=; _owl_change_owner "$@"; }
