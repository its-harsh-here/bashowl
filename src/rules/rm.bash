# rm: deletes files and folders
# kind: 1
# options: -f, -i, -I, -r, -R, -d, -v, --force, --recursive, --interactive, --interactive=always, --interactive=once,
#     --interactive=never, --interactive=no, --recurs, --dir, --verbose, --one-file-system, --preserve-root, --preserve-root=all, --no-preserve-root
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/empty; echo x > 'my file'; ln -s old link; mkdir -m 0 closed
# examples:
#   $ rm a.log
#   deletes 1 file (10 B): a.log
#   $ rm a.log b.log nofile
#   deletes 2 files (21 B): a.log  b.log
#   nofile does not exist
#   $ rm old
#   old is a folder, so rm skips it without -r
#   $ rm -r old/empty
#   deletes 1 folder: old/empty
#   $ rm -d old
#   old is not empty, so rm refuses it
#   $ rm 'my file'
#   deletes 1 file (2 B): my file
#   $ rm *.txt
#   nothing matches *.txt
#   $ rm -i a.log
#   deletes 1 file (10 B): a.log
#   it will ask before deleting
#   $ rm -rf /
#   this is your entire system
#   rm refuses to delete / itself
#   $ rm -rf $nothing/
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ rm -- -odd
#   -odd does not exist
#   $ rm -r old b.log
#   deletes 1 file and 2 folders (11 B): old  old/empty  b.log
#   $ rm link
#   deletes 1 file (3 B): link
#   $ rm -r link/
#   deletes 1 folder: link/empty
#   link is a link: with a slash at the end, rm empties its folder and keeps the link
#   $ rm old/../a.log
#   deletes 1 file (10 B): old/../a.log
#   $ rm *.log
#   deletes 2 files (21 B): a.log  b.log
#   $ sudo bash -c 'cd old && rm -r empty; rm ../b.log'
#   deletes 1 file and 1 folder (11 B): old/empty  old/../b.log
#   each part is judged on your files as they are now
#   $ sudo bash -c 'rm -rf "$nothing/"'
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ sudo rm -r closed
#   deletes at least 1 folder: closed
#   this runs with sudo, so there may be more than I can see
#   $ sudo rm a.log > /etc/new
#   you may not write to /etc/new, and sudo does not cover the > part, so rm will not run
#   $ rm -r closed
#   no preview: you may not look inside closed
#   $ rm -r .
#   rm refuses to delete .
#   $ rm $(ls)
#   no preview: $(ls) is only known once it runs

_owl_rm() {
  _owl_getopt 'd/dir f/force i/ I/ /interactive:: /one-file-system /no-preserve-root /preserve-root:: rR/recursive v/verbose' "$@" || return
  local apart= mounts=() p l here odd= lap= rec= stay= sys=() todo=() ask= force= at=0 keys=() late=() real=(); local -A gone=() dirs=()
  _owl_has '[rR]' recursive && rec=1
  for p in "${flags[@]}"; do                                             # the last of -f, -i and -I decides
    case $p in
      -i | --interactive) ask=all force= ;; -I) ask=once force= ;; --force) ask= force=1 ;;
      --interactive=*)
        _owl_pick --interactive "${p#*=}" 'never|no|none' once 'always|yes' || return
        case ${reply[0]} in never) ask=never ;; once) ask=once force= ;; *) ask=all force= ;; esac ;;
      --preserve-root=*) [[ ${p#*=} == all ]] || { _owl_fails "rm stops with an error: --preserve-root can only be 'all'"; return; }; apart=1 ;;
      --no-preserve-root) [[ "$*" == *--no-preserve-root* ]] || { _owl_fails "rm wants --no-preserve-root written out in full"; return; } ;;
    esac
  done
  (( ${#args[@]} )) || [[ $force ]] || last=fail
  here=$(builtin pwd -P)
  for p in "${args[@]}"; do
    [[ $force && -d $p && ${todo[0]} ]] && late+=("$p")
    if [[ $p =~ ^/+$ ]]; then
      warn+=("this is your entire system") grave+=("this is your entire system")
      if [[ ! $rec ]]; then _owl_fails "$p is a folder, so rm skips it without -r"
      elif [[ "${flags[*]}" =~ .*(--no-preserve-root|--preserve-root) && ${BASH_REMATCH[1]} == --no* ]]; then todo+=("$p")
      else _owl_fails "rm refuses to delete $p itself"; fi
      continue
    fi
    l=${p%"${p##*[!/]}"}
    [[ -d $p && ! $rec && $force && ( $l == @(.|*/.) || ( $p == */ && -L $l ) ) ]] && _owl_has d dir && { why="$p with -d and -f ends differently in different versions of rm"; return; }
    [[ -e $p && $force && $l == *[!./]*/@(.|..) ]] && for l in "${todo[@]}"; do [[ -d $l ]] && { why="$p may be gone by then, and rm refuses it only if it is still there"; return; }; done
    [[ -e $p ]] && case ${p%"${p##*[!/]}"} in . | .. | */. | */..) _owl_fails "rm refuses to delete $p"; continue ;; esac
    if [[ -d $p && ! -L $p ]]; then                                      # link/ too: rm empties its folder and keeps the link
      if [[ $rec ]]; then
        [[ -n $HOME && $p -ef $HOME ]] && { warn+=("this is your whole home folder"); grave+=("this is your whole home folder"); }
        [[ $p =~ ^/+[^/]+/*$ ]] && { sys+=("$p"); top+=("$p"); }
        todo+=("$p")
      elif _owl_has d dir; then if _owl_empties "$p"; then todo+=("$p"); else _owl_fails "$p is not empty, so rm refuses it"; fi
      else _owl_fails "$p is a folder, so rm skips it without -r"; fi
    elif [[ -e $p || -L $p ]]; then todo+=("$p")
    elif [[ ! $force ]]; then _owl_missing "$p"
    elif _owl_hidden "$p"; then return; fi
  done
  if [[ ! $rec && ${late[0]} ]]; then                                    # rm -f link link/: the folder is refused only if it is still there
    for l in "${todo[@]}"; do [[ -d $l || -L $l ]] && odd=1; done
    [[ $odd ]] && { _owl_real "${late[@]}"; for p in "${!late[@]}"; do
      _owl_plain "${late[p]}" "${real[p]}" || { why="${late[p]} goes through a link or .., and what comes before it may be gone by then"; return; }; done; }
    odd=
  fi
  for p in "${todo[@]}"; do l=${p%"${p##*[!/]}"}; [[ $p == */ && -L $l ]] && stay=$l; done
  [[ $stay ]] && (( ${#args[@]} > 1 )) && { why="$stay is a link with a slash at the end, next to other names"; return; }
  [[ $rec ]] || flat=1; _owl_under "${todo[@]}"; flat=
  if [[ $stay ]]; then
    _owl_may rwx "$stay/" || { why="you may not change what is in $stay"; return; }
    found=("${found[@]:1}"); note+=("$stay is a link: with a slash at the end, rm empties its folder and keeps the link")
    [[ $force ]] || last=fail
  elif (( ${#todo[@]} > 1 )); then
    _owl_once "${todo[@]}" || return
    local -A all=(); (( ${#reply[@]} < ${#todo[@]} )) && lap=1; for p in "${keys[@]}"; do all[${p:-/}]=1; done; [[ ${all[/]} ]] && lap=1
    at=0; gone=(); for p in "${keys[@]}"; do      # deleted already, so rm reports an error
      l=${todo[at++]}; [[ $odd ]] && ! _owl_plain "$l" "$p" && { why="$l goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ -d ${todo[at-1]} || -L ${todo[at-1]} ]] && odd=1
      [[ ${gone[/]} && ! $force ]] && last=fail
      l=${p:-/}; while [[ $p ]]; do
        [[ ${gone[$p]} && ! $force ]] && last=fail; [[ $rec ]] || break
        p=${p%/*}; [[ $p && ${all[$p]} ]] && lap=1
      done; gone[$l]=1
    done
    [[ $lap ]] && { _owl_once "${found[@]}" || return; found=("${reply[@]}"); }
  fi
  (( ${#sys[@]} )) && warn+=("includes top-level system folders: ${sys[*]:0:6}")
  (( ${#todo[@]} )) && { _owl_mounts; _owl_rm_mounts || return; }
  del+=("${found[@]}")
  p=                                                                     # questions come first: only three notes fit on screen
  if [[ $ask == once ]]; then [[ $rec || ${#args[@]} -gt 3 ]] && (( ${#args[@]} )) && p="it will ask once before deleting" asks=1
  elif [[ $ask == all ]] && (( ${#todo[@]} )); then p="it will ask before deleting"; fi
  [[ $p ]] && note=("${note[@]:0:n[6]}" "$p" "${note[@]:n[6]}")
  [[ $names ]] && _owl_has d dir && { why="more than 1500 names are too many to check with -d"; return; }
  [[ $names ]] && { more=1 last=maybe; note+=("these are more than 1500 names, and only the first ones were looked at"); }
  [[ $force || $ask == @(all|never) ]] || asks=${asks:-0}                   # then it still asks about read-only files
}
_owl_mounts() { # where disks and other folders are attached, into mounts
  local p
  while read -r _ _ _ _ p _; do [[ $p != / ]] && { printf -v p %b "$p"; mounts+=("$p"); }; done < /proc/self/mountinfo
} 2>/dev/null
_owl_mounted() { # path : is a disk, folder or file attached right there? After _owl_mounts
  local p=${1%"${1##*[!/]}"}; [[ " ${mounts[*]} " == *"/${p##*/} "* && ! -L $p && " ${mounts[*]} " == *" $(realpath -- "$p") "* ]]
}
_owl_rm_mounts() { # rm empties a folder where a disk is attached, but the folder itself stays, and so do the ones around it
  local i m p q f dev left=() held=() lost=() skips=() rest old= more_than_one; local -A stays=() bare=() names=()
  for p in "${mounts[@]}"; do names[/${p##*/}]=1; done                       # a single file can be attached too, as /etc/hosts is in a container
  for p in "${todo[@]}"; do p=${p%"${p##*[!/]}"}; [[ -d $p || ${names[/${p##*/}]} ]] && break; p=; done
  [[ $p ]] || return 0
  _owl_once "${todo[@]}" || return
  for i in "${!todo[@]}"; do
    p=${todo[i]%"${todo[i]##*[!/]}"}; [[ ( -d ${todo[i]} || ${names[/${p##*/}]} ) && ! -L $p && ${todo[i]} =~ [^/] ]] || continue
    for m in "${mounts[@]}"; do
      [[ $m == "${keys[i]}" || $m == "${keys[i]}"/* ]] || continue
      [[ $apart ]] && { why="--preserve-root=all with attached disks is not covered yet"; return 1; }
      rest=${m#"${keys[i]}"} rest=${rest#/} last=fail; f=${todo[i]}; [[ $f == */ ]] || f+=/; q=$f$rest; [[ $rest ]] || q=$p      # as find writes it
      held+=("$q"); [[ -d $q ]] && _owl_empty "$q" && bare[$i/$q]=$rest
      if _owl_has '' one-file-system && [[ $rest && $(stat -c %d -- "$q") != $(stat -c %d -- "$p") ]]; then
        for dev in "${found[@]}"; do [[ $dev == "$q"/* ]] && stays[$dev]=1; done
      elif [[ $rest && -d $q ]]; then lost+=("$q"); fi
      while [[ $rest ]]; do stays[$f$rest]=1; [[ $rest == */* ]] || break; rest=${rest%/*}; done
      stays[${todo[i]}]=1
    done
  done
  (( ${#bare[@]} )) && { _owl_rm_skips || return; }
  (( ${#stays[@]} )) || return 0
  (( ${#lost[@]} )) && { _owl_list "${lost[@]}"; warn+=("what is on the disk${more_than_one:+s} attached at $f goes too"); }
  _owl_list "${held[@]}"; if [[ $more_than_one ]]; then note+=("disks or folders are attached at $f, so these stay"); elif [[ -d ${held[0]} ]]; then note+=("$f is where a disk or folder is attached, so it stays"); else note+=("$f is attached from somewhere else, so it stays"); fi
  for f in "${found[@]}"; do [[ ${stays[$f]} ]] || left+=("$f"); done; found=("${left[@]}")
}
_owl_rm_skips() { # before 9.0, rm had a bug: when it can't delete an empty folder, it leaves out the file that comes next
  local release d k was n t
  read -r release < <(LC_ALL=C command rm --version 2>/dev/null); [[ $release == *" "[1-8].* ]] || return 0
  for k in "${!bare[@]}"; do
    i=${k%%/*} q=${k#*/}
    if [[ ! ${bare[$k]} ]]; then
      for (( n = 0; n < ${#args[@]}; n++ )); do [[ ${args[n]} == "${todo[i]}" ]] && break; done; f=${args[n+1]}
      (( n + 1 >= ${#args[@]} )) || [[ -d $f && ! -L $f ]] || { why="this version of rm has a bug: it may leave out $f, because it cannot delete $q"; return 1; }
      continue
    fi
    d=${q%/*}/ was=; [[ $rec ]] || continue
    while IFS=$'\t' read -r -d '' t f; do                                  # in the order in which rm meets them
      if [[ $was ]]; then was=; [[ $t == d ]] || { stays[$d$f]=1; skips+=("$d$f"); }
      elif [[ ${bare[$i/$d$f]+x} ]]; then was=1; fi
    done < <(find "${d/#-/./-}" -mindepth 1 -maxdepth 1 -printf '%y\t%f\0' 2>/dev/null)
  done
  (( ${#skips[@]} )) || return 0
  t=(); for p in "${skips[@]}"; do
    n=0 f=$(realpath -m -- "${p%/*}")/${p##*/}; for d in "${keys[@]}"; do [[ $f == "$d" || $f == "$d"/* ]] && (( n++ )); done
    (( n > 1 )) && { why="$p comes up twice, and this version of rm has a bug and may leave it out"; return 1; }
    [[ $f == /@(dev|proc|sys)/* ]] || t+=("$p")                          # what the kernel puts there is no file to miss
  done
  (( ${#t[@]} )) || return 0
  _owl_list "${t[@]}"; note+=("this version of rm has a bug and leaves out $f, next to an attached disk")
}
_owl_list() { # names : the first three and how many more, into f. The caller's more_than_one says if there are several
  local p l=(); local -A once=(); for p in "$@"; do [[ ${once[$p]} ]] || l+=("$p"); once[$p]=1; done
  printf -v f '%s, ' "${l[@]:0:3}"; f=${f%, }; more_than_one=${l[1]:+1}; (( ${#l[@]} > 3 )) && f+=" and $(( ${#l[@]} - 3 )) more"; return 0
}
_owl_empties() { # folder : is it empty once the names in todo are gone? rm works through its names in order
  local q d same=(); _owl_listed "$1" || return
  while (( at < ${#todo[@]} )); do
    q=${todo[at++]}; q=${q%"${q##*[!/]}"}; [[ $q == */* ]] || q=./$q
    d=${q%/*}; d=${d:-/}; dirs[$d]=1 gone[$d/${q##*/}]=1
  done
  for d in "${!dirs[@]}"; do [[ $d -ef $1 ]] && same+=("$d"); done
  (( ${#same[@]} )) || { _owl_empty "$1"; return; }
  while IFS= read -r -d '' q; do
    for d in "${same[@]}"; do [[ ${gone[$d/$q]} ]] && continue 2; done; return 1
  done < <(find "${1/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null || printf '/\0')
}
_owl_rm_allowed() { # will rm ask about read-only files?
  local p d i ro=()
  for p in "${del[@]:n[0]}"; do
    [[ ${kind[$p]} == l ]] && continue
    [[ ${kind[$p]} == d ]] && ! { _owl_may r "$p" && { [[ -r $p ]] || _owl_may x "$p"; }; } && ! _owl_kernels "$p" && { why="you may not look inside ${p#./}"; return; }
    [[ ${kind[$p]} == d && ! -r $p ]] && ! _owl_may wx "$p" && { why="you may not change what is in ${p#./}"; return; }     # they see what is in it, and bashowl doesn't
    _owl_may w "$p" || ro+=("${p#./}")
  done
  [[ $asks ]] && (( ${#ro[@]} || more )) || return 0
  if [[ $stdin ]]; then                                                  # rm asks only when its input is a terminal
    _owl_expand "$stdin" || return; [[ ${reply[0]} == /dev/@(tty*|pts/*|stdin|console) ]] || return 0
  fi
  i=$(( ${#ro[@]} - 1 )); d="${ro[0]} is read-only, so rm will ask about it"
  if (( i < 0 )); then d="rm will also ask about read-only files, if there are any among the rest"
  elif (( more )); then d="${ro[0]} and maybe others are read-only, so rm will ask about each"
  elif (( i )); then d="${ro[0]} and $i more are read-only, so rm will ask about each"; fi
  note=("${note[@]:0:n[6]+asks}" "$d" "${note[@]:n[6]+asks}")
}
