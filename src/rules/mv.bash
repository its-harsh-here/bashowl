# mv: moves or renames files and folders
# kind: 1
# options: -b, -f, -i, -n, -S .bak, -t old, -T, -u, -v, -Z, --backup, --backup=numbered, --context, --debug, --exchange, --force, --interactive, --no-clobber,
#     --no-copy, --no-target-directory, --strip-trailing-slashes, --suffix=.bak, --target-directory=old, --update, --update=none, --verbose
# declined: -n --backup
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub; echo x > old/a.log; echo 1 > 'my file'; ln -s a.log link; touch -d 2020-01-01 b.log
# examples:
#   $ mv a.log c.log
#   moves a.log to c.log
#   $ mv a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   $ mv a.log b.log old
#   moves 2 items to old/
#   overwrites 1 file (2 B): old/a.log
#   $ mv -t old a.log b.log
#   moves 2 items to old/
#   overwrites 1 file (2 B): old/a.log
#   $ mv 'my file' new
#   moves my file to new
#   $ mv -b a.log b.log
#   moves a.log to b.log
#   keeps the old b.log as b.log~
#   $ mv --backup=numbered a.log old
#   moves a.log to old/a.log
#   keeps the old old/a.log as old/a.log.~1~
#   $ mv -u a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   $ mv -u b.log a.log
#   a.log is not older, so -u leaves it alone
#   $ mv -n a.log b.log
#   b.log exists, so -n leaves it alone
#   $ mv -i a.log b.log
#   moves a.log to b.log
#   overwrites 1 file (11 B): b.log
#   it will ask before overwriting
#   $ mv -T a.log old
#   old is a folder, so mv will refuse
#   $ mv -- -odd new
#   -odd does not exist
#   $ mv link old
#   moves link to old/link
#   $ mv old old/sub
#   old cannot go inside itself, so mv will refuse
#   $ mv a.log nofolder/
#   nofolder/ is not a folder, so mv will refuse
#   $ mv nofile old
#   nofile does not exist
#   $ mv a.log a.log
#   a.log and a.log are the same file
#   $ mv *.txt old
#   nothing matches *.txt
#   $ mv src/../a.log a.log old
#   moves a.log to old/a.log
#   overwrites 1 file (2 B): old/a.log
#   src/../a.log does not exist

# mv, cp and install share what follows. It goes through the same questions in the same order as copy_internal() in coreutils.
_owl_place() { # mv|cp|install : reads the options in flags, and works out where each source lands
  local verb=$1 n=${#args[@]} s bare t f v w i dest base dir into= src keys=() real_src=() at=0 k here odd= asks= left= intree= bk
  local exact= rec= deref= never= links= force= mode= dates= inter= keep= newer= bak= end= hollow= tidy= anew= hard= sym= parents= strip= alone= follow= exch= nocopy= stay_on= release= tdir=()
  local unasked=; [[ $verb == cp ]] && unasked=' without -r'
  local way= from= fresh=0; local -A seen=() copied=() gone=() above=() landed=() built=() highest=() device=() shut=()
  for f in "${flags[@]}"; do
    v=${f#*=}
    case $f in
      --interactive) inter=1 keep= ;; --no-clobber) keep=-n inter= ;; --force) if [[ $verb == mv ]]; then inter= keep=; else force=1; fi ;;
      --recursive) rec=1 ;; --archive) rec=1 deref=never links=1 mode=1 dates=1 ;; -d) deref=never links=1 ;;
      --no-dereference) deref=never ;; --dereference) deref=always ;; -H) deref=named ;;
      --link) hard=1 ;; --symbolic-link) sym=1 ;; --remove-destination) anew=1 ;; --attributes-only) hollow=1 ;;
      --parents | --path) parents=1 ;; --strip-trailing-slashes) strip=1 ;; --one-file-system) stay_on=-xdev ;;
      -p | --preserve) mode=1 dates=1 ;;
      --preserve=* | --no-preserve=*)
        w=1; [[ $f == --no* ]] && w=
        while :; do
          _owl_pick "${f%%=*}" "${v%%,*}" mode timestamps ownership links context xattr all || return
          case ${reply[0]} in
            mode) mode=$w ;; timestamps) dates=$w ;; links) links=$w ;; all) mode=$w links=$w dates=$w ;;
            context) [[ ! $w || -e /sys/fs/selinux/enforce ]] || { _owl_fails "this system has no SELinux, so $f will stop $verb"; return; } ;;
          esac
          [[ $v == *,* ]] || break; v=${v#*,}
        done ;;
      --update) newer=older ;;
      --update=*) _owl_offers "$f" 'update[=' || return
        if _owl_has '' interactive || _owl_has '' no-clobber || { [[ $verb == mv ]] && _owl_has '' force; }; then
          _owl_release; [[ $release == *" 9."[34] ]] && { why="$cmd ${release##* } mixes up $f with -i, -n and -f"; return; }; fi
        _owl_pick --update "$v" all none none-fail older || return
        newer=${reply[0]}; [[ $newer == all ]] && newer=; [[ $newer == none-fail ]] && { _owl_offers "$f" none-fail || return; } ;;
      --debug) _owl_offers "$f" "$f" || return ;;
      --no-copy) nocopy=1; _owl_offers "$f" "$f" || return ;;
      --exchange) exch=1; _owl_offers "$f" "$f" || return ;;
      --keep-directory-symlink) follow=1; _owl_offers "$f" "$f" || return ;;
      --sparse=*) _owl_pick --sparse "$v" auto always never || return ;;
      --reflink) v=always ;;&
      --reflink=*) _owl_pick --reflink "$v" auto always never || return; v=${reply[0]} ;;&
      --reflink*) [[ $v == always ]] && { why="--reflink works only on some disks, and only cp can find out"; return; } ;;
      --target-directory=*) (( ${#tdir[@]} )) && { _owl_fails "only one -t is allowed"; return; }; tdir=("$v") ;;
      --no-target-directory) alone=1 ;;
    esac
  done
  _owl_backups || return
  [[ $hard && $sym ]] && { _owl_fails "-l and -s do not go together"; return; }
  [[ $newer == none* && ! $keep ]] && keep=--update=$newer newer=
  [[ $keep ]] && newer=
  [[ $bak && ( $keep || $exch ) ]] && { why="a backup with ${keep:---exchange} ends differently in different versions of $verb"; return; }
  if [[ $verb == install ]]; then anew=1 deref=always; elif [[ $verb == mv ]]; then rec=1 deref=never
  elif [[ ! $deref ]]; then deref=always; [[ $rec && ! $hard ]] && deref=never; fi
  (( n > ! ${#tdir[@]} )) || { last=fail; return; }
  src=("${args[@]}")
  if [[ $alone ]]; then
    (( ${#tdir[@]} )) && { _owl_fails "-t and -T do not go together"; return; }
    (( n == 2 )) || { _owl_fails "$verb -T takes two names"; return; }
  fi
  if (( ${#tdir[@]} )); then
    dest=${tdir[0]} into=1; [[ $dest && -d $dest ]] || [[ $lead && $dest && ! -e $dest && ! -L $dest ]] || { _owl_hidden "$dest" || _owl_fails "${dest:-an empty name} is not a folder, so $verb will refuse"; return; }
  else
    dest=${args[n-1]}; src=("${args[@]:0:n-1}"); [[ -d $dest && ! $alone ]] && into=1
  fi
  if [[ $strip && ! ( $verb == mv && ${#src[@]} -eq 1 && ${#tdir[@]} -eq 0 && ! $alone ) ]]; then   # mv with two names tries before it strips
    for i in "${!src[@]}"; do s=${src[i]}; s=${s%"${s##*[!/]}"}; src[i]=${s:-${src[i]:0:1}}; done
    if [[ $verb == mv && $alone && $dest == *[!/]*/ ]]; then _owl_release; [[ $release == *" "[1-8].* ]] || dest=${dest%"${dest##*[!/]}"}; fi  # before 9.0 only the source
  fi
  [[ $parents && ! $into ]] && { _owl_fails "--parents needs a folder to copy into"; return; }
  if [[ ! $into && ( ${#src[@]} -gt 1 || $dest == */ || ! $dest ) ]]; then
    if [[ $verb == mv && $bak$exch && $dest == *[!/]*/ ]]; then            # the slash counts only once the old one has been moved aside
      s=; [[ -d ${src[0]} && ! -L ${src[0]%"${src[0]##*[!/]}"} ]] && s=1; f=${dest%"${dest##*[!/]}"}
      [[ $bak && ! $s && -d $f && ! -L $f || $s && -e $f && ! -d $f ]] && { why="$dest ends with a slash, and only one of the two is a folder"; return; }
    fi
    if [[ ${#src[@]} -eq 1 && $dest == *[!/]* && ! -L ${dest%"${dest##*[!/]}"} ]] && [[ -d $dest || -d ${src[0]} && ! -L ${src[0]} && $rec ]]; then dest=${dest%"${dest##*[!/]}"}
    elif [[ -d $dest && $alone && $newer$keep ]]; then why="$dest is a link to a folder, which is not covered yet with $verb -T and -u or -n"; return
    else _owl_hidden "$dest" || _owl_fails "${dest:-an empty name} is not a folder, so $verb will refuse"; return; fi
  fi
  if [[ ! $into && ! $lead && $dest == */* && ! -d ${dest%/*}/ ]]; then _owl_hidden "${dest%/*}" || _owl_fails "there is no folder ${dest%/*}, so $verb will refuse"; return; fi
  if [[ $lead ]]; then                                                   # install -D makes them even when the file is missing
    if [[ $into ]]; then _owl_folders "$dest" || return; elif [[ $dest == */* ]]; then _owl_folders "${dest%/*}" || return; fi
  fi
  if (( ${#src[@]} > 1 )); then
    _owl_once "${src[@]}" "$dest/." || return; real_src=("${keys[@]}"); here=$(builtin pwd -P)
    [[ $bak$parents$hard$sym$exch$newer$hollow || $anew && $verb == cp || $deref == named || $rec && $deref == always ]] && ! _owl_apart && return
  fi
  for s in "${src[@]}"; do
    k=${real_src[at++]} base=
    [[ $way ]] && _owl_shuts; way=
    if [[ $parents && $s == */* ]]; then                                   # cp makes these folders first, whatever comes of the file
      [[ /$s/ == */../* ]] && { why="--parents with .. is not covered yet"; return; }
      _owl_tidy "$s"; f=${s%"${s##*[!/]}"}; [[ $f == */* ]] && f=${f%/*} || f=
      w=$f fresh=${#make[@]}
      while [[ $f && ! -d $f ]]; do [[ $f == */* ]] && f=${f%/*} || f=; done      # as far as they are there
      _owl_tidy "$f"; v=${dest%/}${tidy:+/$tidy}
      _owl_shut "$v" || { [[ $why ]] && return; continue; }
      _owl_folders "$v" || { [[ $why ]] && return; continue; }
      [[ $f == "$w" ]] && way=$tidy from=; [[ $way && $s == /* ]] && from=/
    fi
    if [[ ! -e $s && ! -L $s ]]; then
      f=$k; while [[ $f == */* ]]; do [[ ${landed[$f]} ]] && { why="$s may be there by then"; return; }; f=${f%/*}; done
      _owl_missing "$s"; continue
    fi
    bare=${s%"${s##*[!/]}"}; [[ $bare ]] || { why="copying or moving $s is not covered yet"; return; }      # without slashes at the end
    case $bare in
      . | .. | */. | */..)
        if [[ $verb == mv ]]; then f=${dest%"${dest##*[!/]}"}${into:+/${bare##*/}}; [[ $inter && $bak && $s -ef $f && $bare != "$f" ]] && { why="$s and $f are the same folder, and it is unclear if mv asks"; return; }; [[ $inter && ( -e $f || -L $f ) && ! $keep && ! $s -ef $f ]] && { asks=1; (( ${#src[@]} > 1 )) && { why="$s may be gone by then"; return; }; }; if [[ $keep && ( $into || -e $dest || -L $dest ) ]]; then _owl_leaves "$dest"; else _owl_fails "mv cannot move $s"; fi; continue; fi
        [[ $rec ]] || { _owl_fails "$s is a folder, so $verb skips it$unasked"; continue; }
        [[ $parents || ${#src[@]} -gt 1 ]] && { why="$s together with other names or --parents is not covered yet"; return; } ;;
      *) base=${bare##*/} ;;
    esac
    if [[ $k ]]; then                                                    # the names before this one have been moved or copied by now
      [[ $odd ]] && ! _owl_plain "$s" "$k" && { why="$s goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ ${above[$k]} ]] && { why="$s overlaps with something that moves first"; return; }
      f=$k; while [[ $f == */* ]]; do
        f=${f%/*}; [[ ${gone[$f]} ]] && { why="$s overlaps with something that moves first"; return; }
        [[ ${landed[$f]} ]] && { why="$s is inside ${landed[$f]}, which changes first"; return; }
      done
    fi
    if [[ $parents ]]; then _owl_tidy "$s"; t=${dest%/}/$tidy; else t=$dest; [[ $into ]] && t=${dest%/}/$base; fi
    dir=; [[ -d $s && ! ( -L $s && ( $deref == never || ! $rec ) ) ]] && dir=1
    if [[ $verb != mv && -d $s && ! $rec && ! ( -L $s && $deref == never ) ]]; then _owl_fails "$s is a folder, so $verb skips it${unasked}"; continue; fi
    if [[ ${seen[$t]} ]]; then                                           # an earlier name already landed here
      f=${seen[$t]}; _owl_once "$s" "$f" || return
      if (( ${#reply[@]} == 1 )) && [[ $verb != install ]]; then
        v=${s%/*} w=${f%/*}; v=${v%"${v##*[!/]}"} w=${w%"${w##*[!/]}"}      # link//x is behind the link too
        [[ $verb == cp && $s != "$f" && -L $bare && ( $s == */ || $f == */ ) ]] && { why="$s is $f again, once as a link and once as what it leads to"; return; }
        [[ $verb == cp && ! $dir && $s != "$f" && ( $s == */* && -L $v || $f == */* && -L $w ) ]] && { why="$s is $f again, through a link"; return; }
        if [[ $verb == cp ]]; then note+=("$s comes up twice, so cp copies it once"); else _owl_fails "$s has moved already, so mv cannot find it"; fi
      elif [[ $compare && ! $dir ]]; then why="$s and $f would both become $t, and what -C does then is not covered yet"; return
      elif [[ $keep && ( $verb == mv || ! $dir ) ]]; then _owl_leaves "$t" "by then"
      elif [[ $dir && -d $f && ! -L $f ]]; then why="two folders would both become $t"; return
      else [[ $inter && ( $verb == mv || ! $dir ) ]] && asks=1; _owl_fails "two sources share the name ${t##*/}, so $verb will refuse the second"; fi
      continue
    fi
    [[ ! $parents ]] || _owl_shut "$t" || { [[ $why ]] && return; continue; }
    if [[ $verb == mv ]]; then _owl_shift "$s" "$t"; else _owl_put "$s" "$t"; fi || { [[ $why ]] && return; continue; }
    seen[$t]=$s
    [[ $k ]] && landed[${real_src[-1]}/$base]=$t
    if [[ $k && $verb == mv ]]; then
      [[ $dir || -L $bare ]] && odd=1
      for f in "$k" "${real_src[-1]}/$base"; do gone[$f]=1; while [[ $f == */* ]]; do f=${f%/*}; above[${f:-/}]=1; done; done
    fi
  done
  (( left > 1 )) && note+=("$(( left - 1 )) more files stay as they are")
  [[ $asks ]] && note+=("it will ask before overwriting")
  [[ $mode$dates ]] && keeps=1; return 0
}
_owl_shuts() { # once a file is there, cp --parents gives the folders on its way (way, seen from the folder "from") the permissions of the originals
  local p= q f rest=$way/ m now bare=; local -A new=()
  (( me && ${#src[@]} > 1 )) || return 0
  for q in "${make[@]:fresh}"; do [[ ${built[$q]} ]] && new[$q]=1; done; (( ${#new[@]} )) || return 0   # all there already: cp leaves them alone
  for f in "${flags[@]}"; do [[ $f == --no-preserve=* && ,${f#*=} == *,@(m|a)* ]] && bare=1; done
  while [[ $rest ]]; do
    p+=${p:+/}${rest%%/*} rest=${rest#*/} q=${dest%/}/$p
    [[ ${new[$q]} || $mode ]] || continue                                  # with -p, one new folder is enough to change all of them
    m=$(( 8#$(stat -L -c %a -- "$from$p") )); [[ $bare && ! $mode ]] && m=$(( 0777 ))
    now=$m; [[ $mode ]] || now=$(( m & ~8#$(umask) ))
    if [[ ${built[$q]} ]]; then (( (now & 0300) == 0300 )) || { shut[$q]=$from$p; (( (m & 0300) == 0300 )) && shut[$q]='?'; }
    else now=$(( 8#$(stat -L -c %a -- "$q") )); (( (now ^ m) & 0300 )) && shut[$q]='?'; fi
  done
}
_owl_shut() { # path : can cp --parents still make it?
  local p=$1
  while [[ $p == */* ]]; do
    p=${p%/*}; [[ ${shut[$p]} ]] || continue
    [[ ${shut[$p]} == '?' ]] && { why="cp changes the permissions of $p before it gets to ${1##*/}"; return 1; }
    [[ -e $1 || ${built[$1]} ]] || { _owl_fails "cp makes $p read-only like ${shut[$p]}, so ${1##*/} cannot go into it"; return 1; }
  done; return 0
}
_owl_tidy() { # path : without /, // and . where they say nothing, into tidy
  local p rest=$1/; tidy=
  while [[ $rest ]]; do p=${rest%%/*} rest=${rest#*/}; [[ $p && $p != . ]] && tidy+=${tidy:+/}$p; done
  return 0
}
_owl_apart() { # have the sources nothing to do with each other, nor with where they land? Then each can be judged on its own
  local i p; local -A at=()
  for i in "${!src[@]}"; do
    p=${src[i]%"${src[i]##*[!/]}"}; [[ $parents ]] || p=${p##*/}
    for p in "${real_src[i]}" "${real_src[-1]}/$p" ${bak:+"${real_src[-1]}/$p$end"}; do [[ ${at[/$p]} ]] && break 2; at[/$p]=1; done
    p=
  done
  [[ $p ]] || for i in "${!at[@]}"; do p=$i; while [[ $p == /*/* ]]; do p=${p%/*}; [[ ${at[$p]} ]] && break 2; done; p=; done
  [[ $p ]] || return 0
  why="names that have to do with each other are not covered yet with these options"; return 1
}
_owl_leaves() { # path [by then] : it stays as it is
  local w=", so $keep leaves it alone"
  if [[ $keep == *fail ]]; then _owl_fails "$1 exists${2:+ $2}, so $verb refuses it"; return; fi
  (( intree && left++ )) || if [[ $newer ]]; then note+=("$1 is not older, so -u leaves it alone"); else note+=("$1 exists${2:+ $2}$w"); fi
  [[ $keep != -n || $last == fail ]] || last=maybe                         # coreutils 9.2 to 9.4 call this an error
}
_owl_older() { # source target : is the target older, so that -u goes on? Two links are compared as links, not as what they lead to
  local a b
  if [[ ( -L $1 && $never ) || ( -L $2 && $lst ) ]] || [[ $mode && $1 -nt $2 && ! $exact ]] && ! _owl_exact "$2"; then
    a=-L b=-L; [[ $never ]] && a=; [[ $lst ]] && b=
    a=$(stat $a -c %.9Y -- "$1" 2>/dev/null) b=$(stat $b -c %.9Y -- "$2" 2>/dev/null)
    [[ $mode && $b == *.000000000 ]] && (( ${a%.*} - ${b%.*} < 3 && ${a%.*} >= ${b%.*} )) && [[ $a != *.000000000 ]] && { why="the disk of $2 may keep less exact times, and then it is not older"; return 1; }
    (( 10#${a/.} > 10#${b/.} ))
  else [[ $1 -nt $2 ]]; fi
}
_owl_exact() { # path : does its disk keep times exactly? One look is enough
  [[ $mode && ! ( -L $1 && $lst ) && ! $link ]] || return
  [[ $(stat -f -c %T -- "$1") == @(ext2/ext3|xfs|btrfs|tmpfs|overlayfs|zfs|f2fs) ]] && exact=1
}
_owl_folders() { # path : makes the folders on the way to it that are missing, and the last one too
  local p=$1 todo=()
  while [[ $p && ! -e $p && ! ${built[$p]} ]]; do
    [[ -L $p ]] && { _owl_fails "$p is a broken link, so $verb cannot make that folder"; return 1; }
    todo=("$p" "${todo[@]}"); [[ $p == */* ]] || break; p=${p%/*}; p=${p%"${p##*[!/]}"}
  done
  [[ $p && -e $p && ! -d $p ]] && { _owl_fails "$p is not a folder, so $verb will refuse"; return 1; }
  for p in "${todo[@]}"; do [[ ${p##*/} == @(.|..) ]] && { why="$1 goes through . or .. in a folder that is not there yet"; return 1; }; make+=("$p"); kind[$p]=d; built[$p]=1; done
  return 0
}

# Backups: bak is simple, numbered, existing or nothing, and end is what a simple one adds to the name.
_owl_backups() {
  local f v= on= given_end=
  for f in "${flags[@]}"; do
    case $f in --backup) on=1 ;; --backup=*) on=1 v=${f#*=} ;; --suffix=*) on=1 given_end=1 end=${f#*=} ;; esac
  done
  [[ $on ]] || return 0
  highest=()
  [[ $v ]] || { _owl_environment VERSION_CONTROL || return; v=${reply[0]}; }
  [[ $given_end ]] || { _owl_environment SIMPLE_BACKUP_SUFFIX || return; end=${reply[0]}; }
  [[ $end && $end != */* ]] || end='~'
  if [[ $v ]]; then _owl_pick --backup "$v" 'none|off' 'simple|never' 'existing|nil' 'numbered|t' || return; bak=${reply[0]#none}
  else bak=existing; fi
}
_owl_backup_name() { # path : the name its old version gets, into bk
  local p=${1%"${1##*[!/]}"} b d=./ f m; b=${p##*/}; [[ $p == */* ]] && d=${p%/*}/
  if [[ $bak != simple && ! ${highest[$d]} ]]; then                         # one look at each folder is enough
    highest[$d]=1; [[ ! -d $d ]] || _owl_listed "$d" || return
    while IFS= read -r -d '' f; do
      [[ $f =~ ^(.*)\.~([1-9][0-9]*)~$ ]] || continue; b=$d${BASH_REMATCH[1]} f=${BASH_REMATCH[2]}
      (( ${#f} > 17 )) && { why="the numbers of the backups of $b are too long"; return 1; }
      (( f > ${highest[$b]:-0} )) && highest[$b]=$f
    done < <(find "${d/#-/./-}" -mindepth 1 -maxdepth 1 -name '*.~[1-9]*~' -printf '%f\0' 2>/dev/null)
  fi
  m=${highest[$d${p##*/}]:-0}; [[ $bak == simple ]] && m=0
  if (( m )) || [[ $bak == numbered ]]; then bk=$p.~$(( m + 1 ))~; else bk=$p$end; fi
  f=${bk##*/}; (( ${#f} > 60 )) && (( $(LC_ALL=C; printf %s "${#f}") > 255 )) && { why="the name of the backup may be too long"; return 1; }
  return 0
}
_owl_loses_rights() { # Linux takes the setuid and setgid bits away from a file that an ordinary user writes to, and a new file doesn't have them
  local p dropped=0 drops=
  for p in "${over[@]:n[1]}"; do [[ -u $p || -g $p ]] && [[ -f $p && ( -u $p || -x $p ) ]] && { (( dropped++ )) || drops=${p#./}; }; done
  (( dropped )) && _owl_load chmod && _owl_dropped; return 0
}
_owl_release() { [[ $release ]] || read -r release < <(LC_ALL=C command "$cmd" --version 2>/dev/null); } # only for bugs that --help can't know
_owl_backup() { # path : it gets a new name, and what had that name is gone
  _owl_backup_name "$1" || return
  if [[ $bak == simple && $into && $cmd != ln && ! $dest -ef . ]]; then     # a bug that came with 9.1 and went with 9.2
    _owl_release; [[ $release == *" 9.1" ]] && { why="$cmd 9.1 has a bug: it puts $bk into the folder you are in"; return 1; }
  fi
  [[ ! -L $1 && ! -L $bk && $1 -ef $bk ]] && { why="$1 and $bk are one file with two names"; return 1; }
  if [[ -d $bk && ! -L $bk ]]; then
    [[ -d $1 && ! -L $1 ]] && _owl_empty "$bk" || { _owl_fails "$bk is a folder that is in the way of the backup, so $verb will refuse"; return 1; }
  elif [[ -e $bk || -L $bk ]]; then
    [[ -d $1 && ! -L $1 ]] && { _owl_fails "$bk is in the way of the backup, so $verb will refuse"; return 1; }
    over+=("$bk"); swap[$bk]=1
  fi
  back+=("$1" "$bk")
}
_owl_risky() { # is the source itself the file that the backup would replace?
  [[ $bak != numbered && $s == *"${t##*/}$end" && ${s##*/} == "${t##*/}$end" && $s -ef $t$end ]] || return
  _owl_fails "the backup of $t would destroy $s, so $verb will refuse"
}

_owl_shift() { # source target : mv of one thing
  local s=$1 t=$2 bare=${1%"${1##*[!/]}"} there= dir= td= p lst=1 never=1
  [[ -d $s && ! -L $bare ]] && dir=1
  [[ -e $t || -L $t ]] && there=1; [[ -d $t && ! -L $t ]] && td=1
  if [[ $there ]]; then
    [[ $keep ]] && { _owl_leaves "$t"; return 1; }
    _owl_same_move || { [[ $why ]] && return 1; [[ $inter && $s == */ && -L $bare ]] && asks=1; _owl_fails "$s and $t are the same file"; return 1; }
    [[ $s == */ && -L $bare ]] && { why="$s is a link with a slash at the end"; return 1; }
    if [[ $newer && ! $dir ]]; then _owl_older "$s" "$t" || { [[ $why ]] || _owl_leaves "$t"; return 1; }; fi
    [[ $inter ]] && asks=1
  fi
  [[ $s == */ && -L $bare ]] && { why="$s is a link with a slash at the end"; return 1; }
  [[ $exch && ! $there ]] && { _owl_fails "$t does not exist, so there is nothing to exchange"; return 1; }
  if [[ $dir && $there && ! $td && ! $bak$exch ]]; then p="a file"; [[ -L $t ]] && p="a link"; _owl_fails "$t is $p, so mv will refuse to replace it with a folder"; return 1; fi
  [[ ! $dir && $td && ! $bak$exch ]] && { _owl_fails "$t is a folder, so mv will refuse"; return 1; }
  if [[ $there && $bak ]] && _owl_risky; then return 1; fi
  if [[ $dir && ( ! -L $t || ! $there ) ]]; then
    p=$(realpath -m -- "$s"); [[ "$(realpath -m -- "$t")/" == "$p"/* ]] && { [[ $bak && $there ]] && why="mv moves $t aside before it finds that $s cannot go inside itself" || _owl_fails "$s cannot go inside itself, so mv will refuse"; return 1; }
  fi
  if [[ $exch && $td ]]; then p=$(realpath -m -- "$t"); [[ "$(realpath -m -- "$bare")/" == "$p"/* ]] && { _owl_fails "$s is inside $t, so they cannot change places"; return 1; }; fi
  [[ $bak && $td && "$(realpath -m -- "$bare")/" == "$(realpath -m -- "$t")"/* ]] && { why="$s is inside $t, and some versions of mv move that aside and then stop"; return 1; }
  [[ $dir && $td && ! $bak$exch ]] && ! _owl_empty "$t" && { _owl_fails "$t already exists and is not empty, so mv will refuse"; return 1; }
  if [[ $nocopy || $exch ]]; then
    p=.; [[ $t == */* ]] && p=${t%/*}/
    [[ "$(stat -c '%d %m' -- "$bare")" == "$(stat -c '%d %m' -- "$p")" ]] || { _owl_fails "$t is on another disk, so mv will refuse"; return 1; }
  fi
  if [[ $exch ]]; then moved+=("$s" "$t" "$t" "$s"); return 0; fi
  if [[ $there && $bak ]]; then _owl_backup "$t" || return; elif [[ $there && ! $td ]]; then over+=("$t"); fi
  moved+=("$s" "$t")
}
_owl_same_move() { # do s and t lead to the same file, and mv stops because of it? It goes on when one of them is only a link to it
  [[ $s -ef $t ]] || { [[ -L $bare && -L $t ]] || return 0; }
  _owl_once "$s" "$t" || return
  (( ${#reply[@]} == 2 )) || return
  if [[ -L $bare && -L $t ]]; then [[ $bak || "$(stat -c %d:%i -- "$bare")" != "$(stat -c %d:%i -- "$t")" ]]
  else [[ $bak || -L $t || -L $bare && ! -d $t && "$(realpath -- "$s")" != "$(realpath -- "$t")" ]]; fi
}

_owl_put() { # source target [inside] : cp or install of one thing. inside is set for what is in a folder that was named
  local s=$1 t=$2 inside=$3 never= link= dir= lst= there= td= new= p d f skip= real
  [[ $deref == never || ( $deref == named && $inside ) ]] && never=1
  [[ -L $s && $never ]] && link=1
  [[ $link || -e $s ]] || { _owl_fails "$s is a broken link, so $verb cannot copy it"; return 1; }
  [[ ! $link && -d $s ]] && dir=1
  [[ $link || ( $dir && ! $follow ) || ( $rec && ! $dir && ! -f $s ) || $hard$sym$bak$anew ]] && lst=1
  if [[ -e $t || ( $lst && -L $t ) ]]; then there=1
  elif [[ -L $t ]]; then
    [[ $force ]] && { why="$t is a broken link"; return 1; }
    _owl_fails "$t is a broken link, so $verb will not write through it"; return 1
  fi
  [[ -d $t && ! ( $lst && -L $t ) ]] && td=1
  if [[ $force && $bak && ! $into && $s == "$t" && -f $t ]]; then _owl_backup_name "$t" || return; _owl_allow_copy "$s" "$bk"; return; fi
  if [[ $compare && $there ]]; then
    _owl_identical "$s" "$t" && { note+=("$t is like $s already, so -C leaves it alone"); return 1; }
    [[ $why ]] && return 1
  fi
  if [[ $there ]]; then
    if [[ $keep && ! $dir ]]; then _owl_leaves "$t"; return 1; fi
    if [[ $keep && $s -ef $t && ! -L $t ]]; then
      (( ${#src[@]} > 1 )) && { why="copying $s onto itself is not covered yet"; return 1; }
      _owl_leaves "$t"; return 1
    fi
    [[ $keep ]] || _owl_same_copy || { [[ $why || $? == 2 ]] && { [[ $why ]] || note+=("$t is $s already"); return 1; }; _owl_fails "$s and $t are the same file"; return 1; }
    if [[ $newer && ! $dir ]]; then _owl_older "$s" "$t" || { [[ $why ]] || _owl_leaves "$t"; return 1; }; fi
    [[ $inter && ! $dir ]] && asks=1
    if [[ $dir && ! $td && ! $bak ]]; then p="a file"; [[ -L $t ]] && p="a link"; _owl_fails "$t is $p, so $verb will refuse"; return 1; fi
    [[ ! $dir && $td ]] && { _owl_fails "$t is a folder, so $verb will refuse"; return 1; }
    [[ $dir && ! $td ]] && { why="putting a folder in the place of a file ends differently in different versions of $verb"; return 1; }
    if [[ $bak && ! $td ]]; then _owl_risky && return 1; new=1
    elif [[ ! $td ]] && [[ $anew || ( ! $hollow && ( $link || $lst && $rec && ! -f $s && $never ) ) ]]; then new=1
    elif [[ $links && ! $hollow && ! $td && ! $sym$hard ]]; then p=.; [[ $t == */* ]] && p=${t%/*}/
      ! { _owl_may w "$t" && _owl_may w "$p"; } && (( $(stat -L -c %h -- "$t") > 1 )) && new=1; fi
  fi
  if [[ $dir ]]; then _owl_tree; return; fi
  if [[ $sym ]]; then
    p=.; [[ $t == */* ]] && p=${t%/*}/
    if [[ $s != /* && ! $p -ef . ]]; then
      [[ $anew && $there && ! $bak ]] && del+=("$t")
      (( $(stat -c %h -- "$s") > 1 && ${links:-0} && ( ${#src[@]} > 1 || ${#dir} ) )) && { why="$s has a second name, and what cp -s does with both is not covered yet"; return 1; }
      _owl_fails "-s makes links to a relative name only in this folder, so cp will refuse"; return 1
    fi
  elif [[ $hard ]]; then
    p=.; [[ $t == */* ]] && p=${t%/*}/
    _owl_linkable "$s" "$p" "$never" || return
  fi
  if [[ $sym$hard ]]; then
    [[ $there && ! $new && ! $force ]] && [[ $sym || ! $inter ]] && { _owl_fails "$t exists, and -${sym:+s}${hard:+l} does not replace it without -f"; return 1; }
    new=1
  elif [[ ! $link ]]; then
    [[ -p $s || -S $s ]] && { why="$s is not a normal file"; return 1; }
    [[ $rec && ! -f $s && ! $copy_contents ]] && { why="$s is a device"; return 1; }
    _owl_may r "$s" || { why="you may not read $s"; return 1; }
    if [[ $there && ! $new ]]; then
      [[ -c $t ]] && return 0
      [[ -b $t ]] && warn+=("this writes over the disk $t itself")
      [[ -p $t || -S $t ]] && { why="$t is not a normal file"; return 1; }
      if [[ $force ]] && ! _owl_may w "$t"; then                            # cp can't open it, so it deletes it
        [[ -L $t ]] && note+=("$t is a link to a file you may not change, so -f replaces the link")
        new=1
      elif [[ -L $t ]]; then note+=("$t is a link, so the file it points to changes"); t=$(realpath -- "$t"); t=${t#"$PWD"/}; fi
      if [[ $hollow && ! $new ]]; then
        if [[ $mode ]] && [[ $(stat -L -c %a -- "$s") != $(stat -L -c %a -- "$t") ]]; then chg+=("$t"); what="permissions on"; fi
        note+=("$t keeps its text, because of --attributes-only"); return 0
      fi
    fi
  fi
  [[ $sym$link && ( ! $there || $bak ) ]] && kind[$t]=l
  if [[ ! $there ]]; then make+=("$t")
  elif [[ $bak ]]; then _owl_backup "$t" || return; make+=("$t")
  else over+=("$t"); [[ $new ]] && swap[$t]=1; fi
  return 0
}
_owl_allow_copy() { # cp -b -f with one name twice copies the file to the name of its backup
  if [[ -d $2 ]]; then _owl_fails "$2 is a folder, so cp will refuse"; return 1; fi
  [[ -L $2 || $hard$sym ]] && { why="$2 is not covered yet as a backup"; return 1; }
  _owl_may r "$1" || { why="you may not read $1"; return 1; }
  if [[ -e $2 ]]; then over+=("$2"); else make+=("$2"); fi
}
_owl_linkable() { # file folder never : may a second name for the file be made there?
  local a b u f=$1; [[ $3 || ! -L $1 ]] || f=$(realpath -- "$1")
  b=$2; while [[ ! -d $b && $b == */* ]]; do b=${b%/*}; done; [[ -d ${b:-/} ]] || b=.
  [[ $mounted ]] || { _owl_load rm && _owl_mounts && mounted=" ${mounts[*]} "; }
  a=.; [[ $f == */* ]] && a=${f%/*}/
  for u in "$a" "${b:-/}"; do [[ ${device[$u]} ]] || device[$u]=$(stat -L -c %d -- "$u"); done     # files of one folder are on one disk
  a=${device[$a]} b=${device[${b:-/}]}
  if [[ $mounted == *"/${f##*/} "* ]]; then a=$(stat -c %d -- "$f"); fi                          # unless one is attached by itself
  if [[ -L $f ]]; then u=$(stat -c %u -- "$f"); elif _owl_owns "$f"; then u=$me; else u=; fi
  [[ $a == "$b" ]] || { _owl_anew_fails "$1 is on another disk, so it cannot get a second name there"; return 1; }
  if (( me )) && [[ $u != "$me" ]]; then
    ! _owl_may rw "$f" || [[ -L $f || ! -f $f || -u $f || ( -g $f && -x $f ) ]] && { why="$1 belongs to someone else, and Linux may not let you link to it"; return 1; }
  fi
  return 0
}
_owl_anew_fails() { if [[ $anew && $there && ! $bak ]]; then why=$1; else _owl_fails "$1"; fi; }
_owl_same_copy() { # 0: cp goes on, 1: it stops, because s and t are the same file, 2: there is nothing left to do
  local sl= tl= one=; [[ -L $s ]] && sl=1; [[ -L $t ]] && tl=1
  [[ $s -ef $t || ( $sl && $tl ) ]] || return 0
  _owl_once "$s" "$t" || return 1; (( ${#reply[@]} == 1 )) && one=1
  if [[ ! $link && ! $s -ef $t ]]; then return 0; fi
  [[ $hard && ( ! $tl && ! $link || $link && $one ) ]] && return 2
  [[ $link && $tl ]] && return ${one:-0}
  if [[ $lst && $tl ]]; then [[ $one ]] && { why="$s would be replaced by itself"; return 1; }; return 0; fi
  if [[ $bak ]]; then [[ ! $one && ( ! $sl || $link ) ]]; return; fi
  [[ $anew && ! $sl && ! $one && ! $dir ]] && return 0
  [[ $hard && $link ]] && return 2
  return 1
}
_owl_tree() { # a folder with everything in it. s, t and the rest come from _owl_put
  local walk= x plain= intree=1
  real=$(realpath -m -- "$s"); p=$(realpath -m -- "$t")
  if [[ "$p/" == "$real"/* && ! ( -L $t && ! $td ) ]]; then why="this copies a folder into itself"; return 1; fi
  [[ $never || ( $deref == named && ! $inside ) ]] || walk=-L
  if [[ $td && $real/ == "${p%/}"/* ]]; then x=${real#"${p%/}"/}; [[ -e $s/${x%%/*} || -L $s/${x%%/*} ]] && { why="$s has something in it that lands on the way to $s"; return 1; }; fi
  p=$s; [[ $p == -* ]] && p=./$p
  if [[ $walk ]]; then
    [[ $(find -L "${p/#-/./-}" -xtype l -type d -print -quit 2>/dev/null) ]] && { why="$s has links to other folders in it"; return 1; }
  elif [[ -L ${p%"${p##*[!/]}"} ]]; then p=${p%"${p##*[!/]}"}/; fi            # find goes into the folder behind a link only with a slash
  _owl_under "$p"
  [[ $hard ]] && { f=.; [[ $t == */* ]] && f=${t%/*}/; [[ $(stat -c %d -- "$p") == $(stat -c %d -- "$f") ]] || { why="$s is on another disk, so its files cannot get a second name there"; return 1; }; }
  if [[ $new && $there ]]; then _owl_backup "$t" || return; there= td=; fi
  [[ $keep$bak$sym$hard$anew$hollow || $newer && $mode ]] || plain=1
  if [[ $newer && $mode && ! $keep$bak$sym$hard$anew$hollow && -d $t ]] && _owl_exact "$t/"; then plain=1; fi
  for f in "${found[@]}"; do
    [[ $skip && $f == "$skip"/* ]] && continue
    d=${f#"$p"} x=${kind[$f]}; [[ $d == /* ]] && d=${d#"${d%%[!/]*}"}
    if [[ $x == f && $d && ! $there$sym$hard ]]; then                      # most names: the same as below, only faster
      _owl_may r "$f" || { why="you may not read $f"; return 1; }
      make+=("${t%/}/$d"); continue
    fi
    if [[ $d && $x == d && ${copied[$real/$d]} ]]; then                     # cp copies a folder it was given by name only once
      _owl_fails "$f was already copied to ${copied[$real/$d]}, so cp refuses to copy it again"; skip=$f; continue
    fi
    [[ $d ]] && d=${t%/}/$d || d=$t
    if [[ $x == d ]]; then
      _owl_may rx "$f" || { why="you may not read $f"; return 1; }
      if [[ ! $there || ! -e $d && ! -L $d ]]; then make+=("$d"); kind[$d]=d
      elif [[ ! -d $d || ( -L $d && ! $follow && $d != "$t" ) ]]; then _owl_fails "$d is in the way of a folder, so $verb leaves that out"; skip=$f
      elif (( me )) && [[ $mode$dates ]] && ! _owl_owns "$d"; then foreign=$d; fi
    elif [[ $plain && $x == f && -f $d && ! -L $d && ! $f -ef $d && ! ( $links && $as ) ]] && { [[ ! $links ]] || _owl_may w "${d%/*}"; } && _owl_may w "$d" && _owl_may r "$f"; then
      if [[ $newer && ! $f -nt $d ]]; then _owl_leaves "$d"; else over+=("$d") asks=${inter:-$asks}; fi      # the same as _owl_put, only faster
    elif [[ $x == f && $sym$hard && ! -e $d && ! -L $d ]] && { [[ $sym && $f == /* ]] || { [[ $hard ]] && _owl_owns "$f"; }; }; then
      make+=("$d"); [[ $sym ]] && kind[$d]=l
    elif [[ $x == [fl] && ! $sym$hard && ( ! $there || ! -e $d && ! -L $d ) ]]; then    # nothing is in the way
      if [[ $x == l && $walk ]]; then _owl_fails "$f is a broken link, so $verb cannot copy it"; continue; fi
      if [[ $x == l ]]; then kind[$d]=l; elif ! _owl_may r "$f"; then why="you may not read $f"; return 1; fi
      make+=("$d")
    else
      [[ $x == l && $sym && ! $never && ! -e $f ]] || [[ $x == [fl] ]] || { why="$f is not a normal file"; return 1; }
      _owl_put "$f" "$d" 1 || { [[ $why ]] && return 1; }
    fi
  done
  copied[$real]=$t
  return 0
}
_owl_mv() {
  needs=folder; local lead= compare= copy_contents= mounted= mounts=()
  _owl_getopt 'b/backup:: f/force i/interactive n/no-clobber S:/suffix: t:/target-directory: T/no-target-directory u/update:: v/verbose Z/context
    /debug /exchange /no-copy /strip-trailing-slashes' "$@" && _owl_place mv
}
_owl_mv_allowed() {
  local p d i
  for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                       # a folder that changes place must itself be writable
    p=${moved[i]} d=${moved[i+1]}; p=${p%"${p##*[!/]}"} d=${d%"${d##*[!/]}"}; [[ $p == */* ]] || p=./$p; [[ $d == */* ]] || d=./$d
    [[ -d $p && ! -L $p && ! ${p%/*}/ -ef ${d%/*}/ ]] && ! _owl_may w "$p" && { why="you may not move ${p#./}, because it is read-only"; return; }
  done
  _owl_has f force || for p in "${over[@]:n[1]}"; do _owl_may w "$p" || { note+=("$p is read-only, so mv will ask first"); break; }; done
}
