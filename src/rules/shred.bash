# shred: overwrites files, so that nothing can bring back what was in them
# kind: 1
# options: -f, -n 1, -s 5, -u, -v, -x, -z, --exact, --force, --iterations=1, --random-source=/dev/urandom, --remove, --remove=wipe, --size=5, --verbose, --zero
# declined: --random-source=b.log, -s 0x5
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; ln b.log same.log; mkdir old; ln -s a.log link; echo x > 'my file'; echo x > locked; chmod 400 locked
# examples:
#   $ shred a.log
#   overwrites 1 file (10 B): a.log
#   $ shred -u a.log
#   deletes 1 file (10 B): a.log
#   $ shred -u 'my file'
#   deletes 1 file (2 B): my file
#   $ shred b.log
#   overwrites 1 file (11 B): b.log
#   b.log has other names too, and what is in them is lost as well
#   $ shred -n 0 a.log
#   a.log stays as it is, because there is nothing to write
#   $ shred link
#   overwrites 1 file (10 B): a.log
#   link is a link, so the file it points to is wiped
#   $ shred -u link
#   deletes 1 file (5 B): link
#   overwrites 1 file (10 B): a.log
#   link is a link, so the file it points to is wiped
#   $ shred locked
#   you may not write to locked
#   $ shred -f locked
#   overwrites 1 file (2 B): locked
#   $ shred old
#   old is a folder, so shred refuses it
#   $ shred nofile
#   nofile does not exist
#   $ shred -u a.log a.log
#   deletes 1 file (10 B): a.log
#   a.log is gone by then
#   $ shred *.txt
#   nothing matches *.txt

_owl_shred() {
  _owl_getopt 'f/force n:/iterations: /random-source: /remove:: s:/size: u/ v/verbose x/exact z/zero' "$@" || return
  local f v p t i passes=3 zero= bytes= remove= force= source= many=() mounts=() real; local -A gone=() done=() names=() held=()
  needs=owner
  for f in "${flags[@]}"; do
    v=${f#*=}
    case $f in
      --force) force=1 ;; --zero) zero=1 ;; -u | --remove) remove=1 ;;
      --iterations=*) [[ $v =~ ^[0-9]{1,9}$ ]] || { _owl_fails "shred -n needs a number"; return; }; passes=$(( 10#$v )) ;;
      --remove=*) _owl_pick --remove "$v" unlink wipe wipesync || return; remove=1 ;;
      --size=*) [[ $v =~ ^[1-9][0-9]{0,17}([cbBkKMGTPE]|[kKMGTPE]i?B)?$|^0$ ]] || { why="the size $v is not covered yet"; return; }; bytes=$v ;;
      --random-source=*)
        [[ $source && $source != "$v" ]] && { _owl_fails "only one --random-source is allowed"; return; }; source=$v ;;
    esac
  done
  (( ${#args[@]} )) || { last=fail; return; }
  if [[ $source && $source != /dev/@(urandom|random|zero) ]]; then
    [[ -e $source ]] || { _owl_fails "$source does not exist"; return; }
    why="$source may be too short"; return
  fi
  (( passes += ${zero:-0} ))
  _owl_once "${args[@]}" || return; local full=("${keys[@]}") reals=() at=-1
  readarray -d '' -t reals < <(realpath -mz -- "${args[@]}" 2>/dev/null)
  (( ${#reals[@]} == ${#args[@]} )) || { why="these names could not be looked up"; return; }
  while IFS=$'\t' read -r -d '' i v p; do names[$p]="$i $v"; done < <(find -L "${args[@]/#-/./-}" -maxdepth 0 -printf '%n\t%s\t%p\0' 2>/dev/null)
  flat=1; _owl_under "${args[@]}"; flat=; [[ $remove ]] && _owl_load rm && _owl_mounts
  for p in "${args[@]}"; do
    (( at++ )); [[ $p == - ]] && { why="- means the output, and where that goes is not covered yet"; return; }
    [[ -e $p ]] || { [[ -L $p ]] && _owl_fails "$p is a broken link, so shred cannot open it" || _owl_missing "$p"; continue; }
    [[ -d $p ]] && { _owl_fails "$p is a folder, so shred refuses it"; continue; }
    [[ -p $p || -S $p ]] && { _owl_fails "$p is not a normal file, so shred refuses it"; continue; }
    [[ -c $p ]] && { why="$p is a device"; return; }
    t=${full[at]} real=${reals[at]}
    [[ ${gone[$t]} ]] && { _owl_fails "$p is gone by then"; continue; }
    [[ $remove && ${gone[$real]} ]] || [[ ${gone[$real]} ]] && { why="$p leads to something that is gone by then"; return; }
    if [[ ! -w $p && ! $root ]] && (( EUID )); then
      [[ $force && -O $p ]] || { _owl_fails "you may not write to $p"; continue; }
    fi
    [[ $remove ]] && _owl_mounted "$p" && { held[$t]=1; _owl_fails "$p is attached from somewhere else, so shred cannot delete it"; }
    [[ -b $p ]] && warn+=("this wipes the whole disk $p")
    f=$p; [[ $p == -* ]] && f=./$p; i=${names[$f]%% *} v=${names[$f]##* }
    if (( passes )) && [[ ${bytes:-$v} != 0 || -b $p ]]; then
      (( i > 1 )) && note+=("$p has other names too, and what is in them is lost as well")
      if [[ ! $remove || -L $p || ${held[$t]} ]] && [[ ! ${done[$real]} ]]; then f=$p; [[ -L $p ]] && { note+=("$p is a link, so the file it points to is wiped"); f=${real#"$PWD"/}; }; over+=("$f"); fi
      done[$real]=1
    elif [[ $remove && $v != 0 && ( -L $p || $i -gt 1 ) ]]; then why="$p has another name that would be emptied"; return
    elif [[ ! $remove ]]; then note+=("$p stays as it is, because there is nothing to write"); fi
    if [[ $remove && ! ${held[$t]} ]]; then
      del+=("$p"); gone[$t]=1
    fi
  done
  (( ${#gone[@]} )) || return
  many=("${over[@]:n[1]}"); over=("${over[@]:0:n[1]}")                     # what is deleted in the end is not overwritten too
  for p in "${many[@]}"; do t=$p; [[ $p == /* ]] || t=$PWD/$p; [[ ${gone[$t]} ]] || over+=("$p"); done
}
