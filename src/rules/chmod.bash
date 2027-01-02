# chmod: changes who may read, write and run files
# kind: 1
# options: -R, -c, -v, -f, --recursive, --changes, --verbose, --silent, --quiet, --reference=b.log, --preserve-root, --no-preserve-root,
#     --rec, -h, -H, -L, -P, --dereference, --no-dereference
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; echo 1 > old/c.log; ln -s ../a.log old/link.log; ln -s nowhere lost; echo x > 'my file'; echo y > ./-odd; chmod 644 *.log old/c.log my* ./-odd; chmod 755 old; chmod 0 closed
# examples:
#   $ chmod 600 a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod 644 a.log
#   $ chmod +x a.log b.log
#   changes permissions on 2 files (21 B): a.log  b.log
#   $ chmod u=rw,go= a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod g=u old/link.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod 777 a.log
#   777 lets every user on this machine change them
#   changes permissions on 1 file (10 B): a.log
#   $ chmod -R 700 old
#   changes permissions on 1 file and 1 folder (2 B): old  old/c.log
#   $ chmod 600 old old/c.log
#   changes permissions on 1 folder: old
#   old is closed by then, so chmod cannot reach old/c.log
#   $ chmod -R a-x old
#   changes permissions on 1 folder: old
#   this closes old to you too, so chmod cannot go inside
#   $ chmod 600 a.log ./a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod --reference=old a.log
#   changes permissions on 1 file (10 B): a.log
#   $ chmod a.log 600
#   a.log is not a mode, so chmod will refuse
#   $ chmod 644 nofile
#   nofile does not exist
#   $ chmod 600 *.txt
#   nothing matches *.txt
#   $ chmod 600 lost
#   lost is a broken link, so chmod cannot change it
#   $ chmod 600 "my file"
#   changes permissions on 1 file (2 B): my file
#   $ chmod -- 600 -odd
#   changes permissions on 1 file (2 B): -odd
#   $ chmod 600 closed/x
#   no preview: you may not look inside closed
#   $ chmod -x a.log -R old
#   changes permissions on 1 folder: old
#   this closes old to you too, so chmod cannot go inside
#   $ chmod 600 /etc/passwd
#   /etc/passwd belongs to someone else, so chmod will refuse it

# What these commands share with chown, chgrp, mkdir, mkfifo and mknod is here too.

# Reads a mode such as 644 or u+x,go= into mc, five numbers for each step: what to do, who, which bits, the bits it names, and how to
# take them. This is how chmod itself works (modechange.c in gnulib). Fails when it is not a mode.
_owl_mode() {
  local m=$1 who op bits v named how; mc=()
  if [[ $m =~ ^[0-7]+$ ]]; then
    (( ${#m} < 20 && 8#$m <= 07777 )) || return
    named=07777; (( ${#m} < 5 )) && named=$(( 8#$m & 06000 | 01777 ))      # 755 leaves the setuid and setgid bits of a folder alone, 00755 doesn't
    mc=(= 07777 $(( 8#$m )) $named -); return
  fi
  while :; do
    [[ $m =~ ^([ugoa]*)([-+=].*)$ ]] || return
    who=0 m=${BASH_REMATCH[2]}
    case ${BASH_REMATCH[1]} in *a*) who=07777 ;; *)
      [[ ${BASH_REMATCH[1]} == *u* ]] && who=$(( who | 04700 )); [[ ${BASH_REMATCH[1]} == *g* ]] && who=$(( who | 02070 )); [[ ${BASH_REMATCH[1]} == *o* ]] && who=$(( who | 01007 )) ;;
    esac
    while [[ $m =~ ^([-+=])([0-7]+|[ugo]|[rwxXst]*)(.*)$ ]]; do
      op=${BASH_REMATCH[1]} bits=${BASH_REMATCH[2]} m=${BASH_REMATCH[3]} v=0 named= how=-
      case $bits in
        [0-7]*) (( who == 0 && ${#bits} < 20 && 8#$bits <= 07777 )) && [[ $m == '' || $m == ,* ]] || return; who=07777 v=$(( 8#$bits )) named=07777 ;;
        u) v=0700 how=copy ;; g) v=070 how=copy ;; o) v=07 how=copy ;;
        *) [[ $bits == *r* ]] && v=$(( v | 0444 )); [[ $bits == *w* ]] && v=$(( v | 0222 )); [[ $bits == *x* ]] && v=$(( v | 0111 ))
           [[ $bits == *s* ]] && v=$(( v | 06000 )); [[ $bits == *t* ]] && v=$(( v | 01000 )); [[ $bits == *X* ]] && how=X ;;
      esac
      mc+=("$op" $who $(( v )) ${named:-$(( who ? who & v : v ))} $how)
    done
    [[ $m ]] || return 0
    [[ $m == ,* ]] || return; m=${m#,}
  done
}
# _owl_adjust MODE FOLDER UMASK : what mc makes of this mode, into new. FOLDER is 1 for a folder.
_owl_adjust() {
  local i v w omit; new=$1
  for (( i = 0; i < ${#mc[@]}; i += 5 )); do
    w=$(( ${mc[i+1]} )) v=$(( ${mc[i+2]} )) omit=$(( $2 ? 06000 & ~${mc[i+3]} : 0 ))
    case ${mc[i+4]} in
      copy) v=$(( v & new )); v=$(( v | (v & 0444 ? 0444 : 0) | (v & 0222 ? 0222 : 0) | (v & 0111 ? 0111 : 0) )) ;;
      X) (( new & 0111 || $2 )) && v=$(( v | 0111 )) ;;
    esac
    v=$(( v & (w ? w : ~$3) & ~omit ))
    case ${mc[i]} in
      =) new=$(( new & ((w ? 07777 & ~w : 0) | omit) | v )) ;;
      +) new=$(( new | v )) ;;
      -) new=$(( new & ~v )) ;;
    esac
  done
}

# _owl_walk RULE names... : calls RULE for every file chmod or chown would come to, in their order, with its facts: p the name, t the type
# (d, f, l ...), m the mode, u and g the owner and group, s the size, ino a number of its own, top whether it was named on the line, and link
# whether it was reached through a link. With rec it goes into folders, and follow says through which links, as in find: P none, H the named ones, L all.
# RULE sets skip to a folder that is not entered. For a plain file it can leave an answer in like[$m,$u,$g], a what or - for no change, which
# then holds for the next file with the same facts. That keeps folders with thousands of files fast. been has the files seen so.
_owl_walk() {
  local rule=$1 show sig p t m u g s ino top link skip= d a=() real=() k=-1 count=0; local -A like=() been=(); shift
  for p in "$@"; do
    [[ -e $p || -L $p ]] || { _owl_missing "$p"; [[ $why ]] && return; continue; }
    [[ $p == [-\(\),!]* ]] && p=./$p; a+=("$p")
  done
  (( ${#a[@]} )) || return 0
  (( ${#a[@]} > 1 )) || [[ -L ${a[0]} ]] && { _owl_real "${a[@]}" || return; }
  while IFS=$'\t' read -r -d '' d t ino m s u g p; do
    if (( ++count > BASHOWL_LIMIT )); then more=1; [[ $last == fail ]] || last=maybe; break; fi
    top= link=; if [[ $d == 0 ]]; then top=1 skip= ; (( k++ )); elif [[ $skip && $p == "${skip%/}"/* ]]; then continue; fi
    [[ $t != l && ( $top || $follow == L ) && -L $p ]] && link=1
    if [[ $t == f && ! $link && ${like[$m,$u,$g]} && ! ${been[$ino]} ]] && { [[ ${like[$m,$u,$g]} == - ]] || _owl_may w "$p"; }; then
      if [[ ! ${shut[*]} ]]; then
        been[$ino]=1; [[ ${like[$m,$u,$g]} == - ]] || { chg+=("$p") ways+=("${like[$m,$u,$g]}") kind[$p]=f size[$p]=$s; }
        continue
      fi
    fi
    sig=$m,$u,$g m=$(( 8#$m )); $rule; [[ $why ]] && return
  done < <(find -$follow "${a[@]}" ${rec:--maxdepth 0} -printf '%d\t%y\t%D:%i\t%m\t%s\t%U\t%G\t%p\0' 2>/dev/null)
  (( count )) || why="these files could not be looked up"
}
_owl_shows() { # the name to show, into show: for a link that was named, the file it leads to
  show=$p; [[ $top && $link && ${real[k]} ]] && show=${real[k]#"$PWD"/}; kind[$show]=$t size[$show]=$s
}

_owl_chmod_one() {
  local w old new naive key=
  if [[ $top && ${shut[*]} ]]; then                                        # chmod works through its names in order, so an earlier one may have closed this
    w=${real[k]}; while [[ $w == */* ]]; do w=${w%/*}; [[ $w && ${shut[$w]} ]] && { _owl_fails "${shut[$w]} is closed by then, so chmod cannot reach $p"; skip=$p; return; }; done
    [[ $p == */* ]] && { _owl_plain "$p" "${real[k]}" || { _owl_through "$p" && { skip=$p; return; }; }; }
  fi
  if [[ $t == l ]]; then                                                   # Linux has no permissions for a link itself
    if [[ $opts == *h* || $rec && $follow == P ]]; then return
    elif [[ $top || $follow == L ]]; then _owl_fails "$p is a broken link, so chmod cannot change it"
    elif [[ $rec && $opts == *D* ]]; then why="$p is a link, and --dereference with -R is not covered yet"; fi
    return
  fi
  [[ ${been[$ino]} ]] && return                                            # once more, with the same mode: nothing new
  old=${now[$ino]:-$m}; [[ $t == d ]] && key=1
  if [[ $opts == *h* && $link ]]; then [[ $t == d ]] || return; new=$old      # the link stays as it is, and so does what it leads to
  elif ! _owl_holds "$p" "$u"; then [[ $why ]] && return; (( theirs++ )) || their=$p; new=$old
  else
    if [[ ! ${done[$key,$old]} ]]; then
      _owl_adjust $old ${key:-0} 0; naive=$new; _owl_adjust $old ${key:-0} $mask
      w=$new; (( new & ~naive )) && [[ $modeopt ]] && odds[$key,$old]=1
      _owl_adjust $w ${key:-0} $mask; (( new == w )) && same[$key,$old]=1; done[$key,$old]=$w   # is a second time without effect?
    fi
    new=${done[$key,$old]}
    [[ ${odds[$key,$old]} ]] && odd=1
    (( new & 02000 && me )) && ! _owl_member "$g" && new=$(( new & ~02000 ))   # Linux drops this bit when you are not in the file's group
  fi
  if (( new != old )); then
    _owl_stuck && return; [[ ${now[$ino]} && $t == d ]] && (( new & 0100 && ! (old & 0100) )) && { why="$p changes twice here"; return; }
    if [[ ${now[$ino]} || ! ${same[$key,$old]} ]]; then                    # only known at the end
      [[ ${first[$ino]} ]] || { first[$ino]=$m; order+=("$ino"); _owl_shows; path[$ino]=$show; }
    else
      _owl_shows; chg+=("$show") ways+=("$what"); (( new & 2 && ! (new & 01000) )) && open=1
    fi
    now[$ino]=$new
  fi
  (( new & 02000 && g == 65534 )) && _owl_weak && { why="this container may not know the group of $p"; return; }
  if [[ $t == f && ${same[$key,$m]} && ( $me == 0 && $u != 65534 || $u == "$me" ) ]] && (( now[$ino] ? now[$ino] == new : 1 )); then
    been[$ino]=1; [[ $link ]] || (( new & 06000 )) || { like[$sig]=-; (( new != m )) && like[$sig]=$what; }
  fi
  [[ $t == d ]] || return
  w=; if (( ! me )) && ! { (( me == EUID )) && _owl_shuts "$u" "$g"; }; then [[ $rec && ! ( -r $p && -x $p ) ]] && more=1; return; fi
  if [[ $u == "$me" ]]; then
    (( new & 0100 )) || { if [[ $top ]]; then w=${real[k]}; else w=$(realpath -- "$p"); fi; shut[${w:-/}]=$p; w=1; }
    (( new & 0400 )) || w=2
    [[ $rec ]] || return
    if [[ $w ]]; then
      (( me )) || { _owl_known gid "$g"; (( $? != 2 )) || { why="this container may not know the group of $p"; return; }; }
      skip=$p; [[ $w == 1 ]] && _owl_empty "$p" || _owl_fails "$( (( new != old )) && echo "this closes $p to you too, so" || echo "$p is closed to you, so") chmod cannot go inside"
    elif [[ ! -r $p || ! -x $p ]]; then more=1; fi                          # it opens by then, but for now nobody can look inside
  elif [[ $rec ]] && ! _owl_may rx "$p"; then skip=$p; _owl_fails "you may not look inside $p"
  elif [[ $rec && ! ( -r $p && -x $p ) ]]; then more=1; fi
}
_owl_through() { # path : does it lead through a folder that is closed by then, by way of a link or ..?
  local d=$1 f
  while [[ $d == */* ]]; do
    d=${d%/*}; for f in "${!shut[@]}"; do [[ ${d:-/} -ef $f ]] && { _owl_fails "${shut[$f]} is closed by then, so chmod cannot reach $1"; return 0; }; done
  done
  return 1
}
_owl_stuck() { # something you could change, but not written to either: a read-only disk, or a file locked with chattr
  [[ $t != l ]] && (( me == 0 && u != 65534 || u == me && m & 0200 )) && ! _owl_may w "$p" && why="$p cannot be changed: its disk is read-only, or the file is locked"
}
_owl_member() { [[ $groups ]] || _owl_groups; [[ $groups == *" $1 "* ]]; }   # are you in this group?
_owl_can() { # the number of a right, from capabilities(7). Has root got it? 0 yes, 1 only for what belongs to its container, 2 no
  local k v w
  w=CapBnd:; (( me != EUID )) || w=CapEff:                                       # what root could get, and for root at the keyboard what it has
  while read -r k v; do [[ $k == "$w" ]] && break; done 2>/dev/null </proc/self/status
  [[ $k == "$w" ]] && (( ! (16#$v >> $1 & 1) )) && (( ! me )) && return 2
  read -r k v w 2>/dev/null </proc/self/uid_map && [[ "$k $v $w" != '0 0 4294967295' ]] && return 1
  return 0
}
# In a container that an ordinary user started, root is that user, with more rights only over the users the container knows. A file of
# anybody else shows up as number 65534, which can also be the container's own nobody.
_owl_weak() { # has root fewer rights here than elsewhere? confined becomes no, ids (only over those users) or less (it lacks some)
  local k; (( me == 0 || me == 65534 )) || return 1
  if [[ ! $confined ]]; then confined=no; for k in 0 1 3; do _owl_can $k; case $? in 1) confined=ids ;; 2) confined=less; break ;; esac; done; fi
  [[ $confined != no ]]
}
_owl_shuts() { # owner group : can permissions keep root at the keyboard out of such a folder? Not where the container knows both
  _owl_weak || return; _owl_can 1; case $? in 0) return 1 ;; 2) return 0 ;; esac
  ! { _owl_known uid "$1" && _owl_known gid "$2"; }
}
_owl_known() { # uid or gid, number : does this container know it? 0 yes, 1 no, 2 it shows up as nobody, which can mean both
  local a b c
  while read -r a b c; do (( $2 >= a && $2 - a < c )) && { (( $2 == 65534 )) && return 2; return 0; }; done <"/proc/self/$1_map"; return 1
}
_owl_holds() { # path, the number of its owner : may whoever runs this change its permissions and times?
  (( $2 == me && me != 65534 )) && return; _owl_weak || { (( $2 == me || me == 0 )); return; }; (( me )) && return 1
  _owl_known uid "$2"; case $? in 0) return 0 ;; 1) return 1 ;; esac
  (( me != EUID )) || { bashowl holds "$1"; case $? in 0) return 0 ;; 1) return 1 ;; esac; }
  why="this container may not know who owns $1"; return 1
}
_owl_strangers() { # words... : after a rule, where root has fewer rights. Declines what the rule could not know
  [[ $last == fail ]] && (( ${#del[@]} + ${#over[@]} + ${#make[@]} + ${#chg[@]} + ${#moved[@]} + ${#back[@]} == n[0] + n[1] + n[2] + n[3] + n[4] + n[7] )) && return   # refused already
  local p d i shut=() in=("${over[@]:n[1]}" "${chg[@]:n[3]}") is=(-uid 65534 -o -gid 65534); local -A all=()
  if [[ $confined == ids ]] && (( me == EUID && me == 0 )); then           # Linux answers for root at the keyboard, and only a change of owner needs more
    _owl_allowed; [[ ! $why ]] && declare -F "${rule}_allowed" >/dev/null && "${rule}_allowed"; [[ $why ]] && return
    case $cmd in
      rm|rmdir|mkdir|unlink|truncate|chmod|chown|chgrp|touch|tee|dd|find) return ;;
      cp) [[ " $*" != *' -'[!-]*([!\\ ])[adp]* && " $*" != *' --'@(a|p)* ]] && return ;;             # a plain copy is a new file of root's own
      mv) for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                 # on one disk, the file only gets another name
          d=.; [[ ${moved[i+1]} == */* ]] && d=${moved[i+1]%/*}/; [[ -e $d && $(stat -c %d -- "${moved[i]}") == "$(stat -L -c %d -- "$d")" ]] || break
          done; (( i < ${#moved[@]} )) || return ;;
    esac; in+=("${args[@]}")
  else
    in+=("${args[@]}" "${del[@]:n[0]}" "${make[@]:n[2]}" "${moved[@]:n[4]}" "${back[@]:n[7]}")
    [[ $confined == less ]] && { is=('!' -uid 0); [[ $cmd == @(chown|chgrp) ]] && { why="root has fewer rights than usual in this container"; return; }; }
  fi
  for p in "${in[@]}"; do
    [[ $p ]] || continue; [[ $p == [/.]* ]] || p=./$p
    [[ -e $p || -L $p ]] && all[$p]=1
    d=${p%"${p##*[!/]}"}; while [[ $d == */* ]]; do d=${d%/*}; [[ -d ${d:-/} ]] && shut+=("${d:-/}"); done
  done
  p=; (( ${#all[@]} )) && IFS= read -r -d '' p < <(find -H "${!all[@]}" \( "${is[@]}" \) -print0 -quit 2>/dev/null)
  [[ $p ]] || (( ! ${#shut[@]} )) || IFS= read -r -d '' p < <(find -H "${shut[@]}" -maxdepth 0 \( "${is[@]}" \) -print0 -quit 2>/dev/null)
  [[ $p ]] || return 0; [[ $p == ./[!/]* ]] && p=${p#./}
  if [[ $confined == less ]]; then why="root has fewer rights than usual in this container"; else why="this container may not know who owns $p"; fi
}
_owl_dropped() { # dropped files, the first is drops, lose the setuid or setgid bit
  (( ! dropped )) || warn+=("$drops$( (( dropped > 1 )) && echo " and $(( dropped - 1 )) more") will no longer run with the rights of its owner or group")
}
_owl_others() { # how many files belong to others
  (( theirs )) || return; last=fail
  if (( theirs == 1 )); then note+=("$their belongs to someone else, so $cmd will refuse it"); else note+=("$theirs of these belong to someone else, so $cmd will refuse them"); fi
}

_owl_chmod() {
  needs=checked what='permissions on'
  local w open= mode= modeopt= only= opts words=() mc=() rec= follow=H here=$PWD groups= theirs=0 their= odd= mask order=() ino old
  local -A val=() shut=() now=() done=() same=() odds=() first=() path=()
  _owl_all "$@" || return
  for w in "${reply[@]}"; do                                               # the mode is the first name, or something like -x anywhere
    if [[ ! $only && $w == -?* && $w != -- && $w != *[!-+=,ugoarwxXst0-7]* ]]; then modeopt=1 mode+=${mode:+,}$w
    else [[ $w == -- ]] && only=1; words+=("$w"); fi
  done
  _owl_options RcvfhHLP 'recursive/R changes/c verbose/v silent/f quiet/f dereference/D no-dereference/h preserve-root/p no-preserve-root/n reference/r:' "${words[@]}" || return
  if [[ $opts == *[hHLPD]* ]] && [[ $(LC_ALL=C command chmod --help 2>/dev/null) != *--no-dereference* ]]; then
    _owl_fails "the chmod on this computer is too old for -h, -H, -L, -P and --dereference"; return
  fi
  if [[ $opts == *r* ]]; then
    [[ $modeopt ]] && { _owl_fails "chmod takes a mode or --reference, not both"; return; }
    w=${val[r]}; [[ -e $w ]] || { _owl_missing "$w"; return; }
    mode=$(stat -L -c %a -- "$w"); mc=(= 07777 $(( 8#$mode )) 07777 -)
  else
    [[ $modeopt ]] || { mode=${args[0]}; args=("${args[@]:1}"); }
    [[ $mode || ${#args[@]} -gt 0 ]] || { last=fail; return; }
    _owl_mode "$mode" || { _owl_fails "${mode:-an empty word} is not a mode, so chmod will refuse"; return; }
  fi
  (( ${#args[@]} )) || { last=fail; return; }
  _owl_umask_for || return; w=${opts//[!hD]/}; w=${w: -1}; opts=${opts//[hD]/}$w; w=${opts//[!HLP]/}    # the last one counts
  if [[ $opts == *R* ]]; then
    rec=-noleaf; follow=${w: -1}; follow=${follow:-H}
    [[ $follow == P && $opts == *D* ]] && { _owl_fails "chmod -R --dereference needs -H or -L"; return; }
    w=${opts//[!pn]/}; [[ ${w: -1} == p ]] && for w in "${args[@]}"; do [[ $w -ef / ]] && { why="--preserve-root with / is not covered yet"; return; }; done
  fi
  _owl_enough; _owl_walk _owl_chmod_one "${args[@]}"; [[ $why ]] && return
  _owl_others
  [[ $odd ]] && last=fail                                                   # the umask holds some of it back, and chmod calls that an error
  for ino in "${order[@]}"; do
    (( now[$ino] == first[$ino] )) && continue
    chg+=("${path[$ino]}"); (( now[$ino] & 2 && ! (now[$ino] & 01000) )) && open=1
  done
  [[ $open ]] && warn+=("${mode:-this} lets every user on this machine change them")
}
