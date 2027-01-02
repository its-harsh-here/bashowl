# install: copies files and sets their permissions, or makes folders
# kind: 1
# options: -b, -c, -C, -d, -D, -m 644, -p, -S .bak, -t old, -T, -v, -Z, --backup, --backup=numbered, --compare, --context, --debug, --directory,
#     --mode=644, --no-target-directory, --preserve-context, --preserve-timestamps, --suffix=.bak, --target-directory=old, --verbose, -o nosuchuser, -g nosuchgroup, --owner=nosuchuser, --group=nosuchgroup
# declined: -s, --strip, -s --strip-program=x, -C -p
# folder: echo 'echo hi' > run.sh; echo 'echo new' > new.sh; mkdir -p old/sub; echo x > old/run.sh; chmod 700 old; ln -s new.sh link; echo 1 > 'my file'; echo 7 > tool2; chmod 4755 tool2; cp run.sh same; chmod 755 same
# examples:
#   $ install run.sh tool2
#   tool2 will no longer run with the rights of its owner or group
#   overwrites 1 file (2 B): tool2
#   $ install run.sh tool
#   creates 1 file: tool
#   $ install -C run.sh same
#   same is like run.sh already, so -C leaves it alone
#   $ install run.sh new.sh
#   overwrites 1 file (9 B): new.sh
#   $ install -m 644 run.sh new.sh old
#   overwrites 1 file (2 B): old/run.sh
#   creates 1 file: old/new.sh
#   $ install -b run.sh old
#   keeps the old old/run.sh as old/run.sh~
#   creates 1 file: old/run.sh
#   $ install 'my file' old
#   creates 1 file: old/my file
#   $ install -D run.sh app/bin/tool
#   creates 1 file and 2 folders: app  app/bin  app/bin/tool
#   $ install -d app/bin app/share
#   creates 3 folders: app  app/bin  app/share
#   $ install -d old
#   changes permissions on 1 folder: old
#   $ install -d new.sh
#   new.sh is not a folder, so install will refuse
#   $ install run.sh link
#   overwrites 1 file (6 B): link
#   $ install old app
#   old is a folder, so install skips it
#   $ install nofile old
#   nofile does not exist
#   $ install run.sh run.sh
#   run.sh and run.sh are the same file
#   $ install run.sh nofolder/tool
#   there is no folder nofolder, so install will refuse
#   $ install -m 9 run.sh tool
#   9 is not a mode, so install will refuse
#   $ install -s run.sh tool
#   no preview: run.sh is not a program, and then -s may delete the copy again

_owl_install() {
  _owl_load mv && _owl_getopt 'b/backup:: c/ C/compare /debug d/directory D/ g:/group: m:/mode: o:/owner: p/preserve-timestamps /preserve-context s/strip
    /strip-program: S:/suffix: t:/target-directory: T/no-target-directory v/verbose Z/context::' "$@" || return
  local lead= compare= copy_contents= folders= cut= f v uid= gid= perm mode=755 group= owner= groups x other= verb=install
  for f in "${flags[@]}"; do
    v=${f#*=}
    case $f in
      --compare) compare=1 ;; --directory) folders=1 ;; -D) lead=1 ;; --strip) cut=1 ;; --mode=*) mode=$v ;; --group=*) group=$v ;; --owner=*) owner=$v ;;
      --strip-program=*) x=$v ;; --debug) _owl_offers "$f" "$f" || return ;;
      --context=*) [[ ! -e /sys/fs/selinux/enforce ]] || { why="--context is not covered yet"; return; } ;;
    esac
  done
  [[ $compare ]] && _owl_has '' preserve-timestamps && { why="-C with -p is an error in some versions of install"; return; }
  [[ $cut && $x ]] && { why="this runs ${x:0:30} on the copy"; return; }
  if [[ $mode =~ ^0*([0-7]{1,4})$ ]]; then mode=${BASH_REMATCH[1]}
  elif [[ $mode =~ ^[ugoa]*([-+=]([rwxXst]*|[ugo]))+(,[ugoa]*([-+=]([rwxXst]*|[ugo]))+)*$ ]]; then mode=
  else _owl_fails "$mode is not a mode, so install will refuse"; return; fi
  if [[ $owner && $owner != *[!0-9]* ]]; then x=$owner; elif [[ $owner ]]; then x=$(id -u -- "$owner" 2>/dev/null) || { _owl_fails "there is no user $owner"; return; }; fi
  [[ $owner ]] && uid=$x; [[ $owner && $x != "$me" ]] && other=$owner
  perm=$mode                                                             # _owl_place has a mode of its own
  if [[ $group && $group != *[!0-9]* ]]; then x=$group; elif [[ $group ]]; then x=$(getent group "$group" 2>/dev/null) || { _owl_fails "there is no group $group"; return; }; x=${x#*:*:} x=${x%%:*}; fi
  [[ $group ]] && gid=$x; _owl_groups; [[ $group && $groups != *" $x "* ]] && other=$group
  if [[ $folders ]]; then
    [[ $cut ]] && { _owl_fails "-d and -s do not go together"; return; }
    _owl_has '' target-directory && { _owl_fails "-d and -t do not go together"; return; }
    _owl_install_folders; return
  fi
  if [[ $cut ]]; then
    local tdir=; _owl_has '' target-directory && tdir=1
    [[ $compare ]] && { _owl_fails "-C and -s do not go together"; return; }
    for f in "${args[@]}"; do
      [[ -f $f && -r $f ]] || continue; x=; IFS= LC_ALL=C read -r -N 4 x < "$f" 2>/dev/null
      [[ $x == $'\x7fELF' || ( $f == "${args[-1]}" && ! $tdir && ${#args[@]} -gt 1 ) ]] || { why="$f is not a program, and then -s may delete the copy again"; return; }
    done
    command -v strip >/dev/null || { why="-s needs strip, which is not installed"; return; }
  fi
  _owl_place install; [[ $why || ! $mode ]] || (( 8#$mode & 06000 )) || _owl_loses_rights
  [[ $other && ! $why ]] && (( me && ${#over[@]} + ${#make[@]} > n[1] + n[2] )) && _owl_fails "only root may give files to $other, so install ends with an error"
}
_owl_install_folders() {
  local p d f x i have want real closes=; local -A built=() shut=()
  _owl_has '' no-target-directory && (( ${#args[@]} > 2 )) && { _owl_fails "install -T takes two names"; return; }
  needs=owner; (( ${#args[@]} )) || { last=fail; return; }
  [[ $other ]] && (( me )) && { why="only root may give folders to $other"; return; }
  (( ! me )) || { if [[ $mode ]]; then (( (8#$mode & 0300) == 0300 )); else [[ ,${flags[*]##*--mode=} =~ ,[ua]+[=+][rsX]*w[rsX]*x ]]; fi || closes=1; }
  for p in "${args[@]}"; do
    d=${p%"${p##*[!/]}"}; d=${d:-${p:0:1}}
    [[ $d ]] || { _owl_missing "$p"; continue; }
    real=$(realpath -m -- "$d")
    if (( ${#shut[@]} )); then                                                                 # does the way there lead through one of them?
      for ((i=1; i<=${#d}; i++)); do
        [[ ${d:i:1} == / || $i == ${#d} ]] || continue
        for x in "${!shut[@]}"; do
          f=$(realpath -m -- "${d:0:i}"); [[ $f == "$x"/* || ( $f == "$x" && $i -lt ${#d} ) ]] && { why="-m closes ${shut[$x]} before $d is reached"; return; }
        done
      done
    fi
    if [[ -d $d ]]; then [[ ${built[$real]} ]] && continue                                     # it gets the permissions anyway
      [[ $mode ]] || { why="${d#./} exists, and what -m changes there is not covered yet"; return; }
      f=$(stat -L -c '%a %u %g' -- "$d"); x=${f#* }; [[ ${uid:-${x% *}} == "${x% *}" && ${gid:-${x#* }} == "${x#* }" ]] && x=
      have=$(( 8#${f%% *} )) want=$(( 8#$mode ))
      if (( (have & 0777) != (want & 0777) || (want & 07000 & ~have) )) || [[ $x ]]; then
        built[$real]=1; [[ $x ]] && what="the owner or permissions of"; what=${what:-permissions on}; [[ -L $d ]] && d=${real#"$PWD"/}                                   # the folder changes, not the link
        chg+=("$d"); fi
    elif [[ -e $d ]]; then _owl_fails "$d is not a folder, so install will refuse"
    else _owl_folders "$d" || { [[ $why ]] && return; continue; }; fi
    if [[ $closes && ( -d $d || ! -e $d ) ]]; then shut[$real]=$d; [[ $PWD/ == "$real"/* ]] && { why="-m closes the folder you are in"; return; }; fi
  done
}
_owl_identical() { # source target : does install -C leave it alone?
  [[ -f $1 && -f $2 && ! -L $2 ]] || return
  local p a; a=$(stat -c '%s %a %u %g' -- "$2")
  [[ ${a%% *} == "$(stat -L -c %s -- "$1")" ]] || return
  [[ $perm ]] || { why="-C with a mode in letters is not covered yet"; return 1; }
  [[ $owner$group ]] && { why="-C with -o or -g is not covered yet"; return 1; }
  [[ $root || $as ]] && { why="-C with ${behind:-sudo} is not covered yet"; return 1; }
  printf -v p %o $(( 8#$perm ))
  [[ ${a#* } == "$p $UID $(id -rg)" && ${#p} -le 3 && $(stat -L -c %a -- "$1") != ???? ]] || return
  [[ -r $1 && -r $2 ]] || return
  command -v cmp >/dev/null || { why="-C needs cmp, to see whether the files differ"; return 1; }
  cmp -s -- "$1" "$2"
}
