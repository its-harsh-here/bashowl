# rmdir: deletes empty folders
# kind: 1
# options: -p, -v, --ignore-fail-on-non-empty, --parents, --verbose
# declined: --p
# folder: mkdir -p empty a/b/c full 'my folder'; echo x > full/a.log; ln -s empty link
# examples:
#   $ rmdir empty
#   deletes 1 folder: empty
#   $ rmdir 'my folder'
#   deletes 1 folder: my folder
#   $ rmdir a/b/c a/b
#   deletes 2 folders: a/b/c  a/b
#   $ rmdir -p a/b/c
#   deletes 3 folders: a/b/c  a/b  a
#   $ rmdir a
#   a is not empty, so rmdir refuses it
#   $ rmdir full
#   full is not empty, so rmdir refuses it
#   $ rmdir --ignore-fail-on-non-empty full empty
#   deletes 1 folder: empty
#   full is not empty, so it stays
#   $ rmdir full/a.log
#   full/a.log is a file, so rmdir refuses it
#   $ rmdir link
#   link is a link, so rmdir refuses it
#   $ rmdir nofolder
#   nofolder does not exist
#   $ rmdir empty/.
#   rmdir cannot delete empty/.
#   $ rmdir no*
#   nothing matches no*

_owl_rmdir() {
  _owl_getopt '/ignore-fail-on-non-empty p/parents /path v/verbose' "$@" || return
  local p l k here odd keep= parents= mounts=() keys=(); local -A gone=()
  _owl_has '' ignore-fail-on-non-empty && keep=1
  _owl_has '' parents || _owl_has '' path && parents=1
  (( ${#args[@]} )) || { last=fail; return; }
  _owl_load rm && _owl_mounts; here=$(builtin pwd -P)
  for p in "${args[@]}"; do
    while :; do
      l=${p%"${p##*[!/]}"}; [[ $p == /* && ! $l ]] && { _owl_fails "rmdir cannot delete /"; break; }
      [[ -e $p || -L $p ]] || { _owl_missing "$p"; break; }
      [[ -L $l ]] && { _owl_fails "$l is a link, so rmdir refuses it"; break; }
      [[ -d $p ]] || { _owl_fails "$p is a file, so rmdir refuses it"; break; }
      case $l in . | */.) _owl_fails "rmdir cannot delete $p"; break ;; .. | */..) [[ $odd ]] && { why="$p may be gone by then"; return; }; _owl_rmdir_full "$p"; break ;; esac
      _owl_once "$p" || return; k=${keys[0]}
      [[ $odd ]] && ! _owl_plain "$p" "$k" && { why="$p goes through a link or .., and what comes before it may be gone by then"; return; }
      [[ ${gone[$k]} ]] && { _owl_fails "$l is gone by then"; break; }
      [[ " ${mounts[*]} " == *" $k "* ]] && { _owl_fails "$l is where a disk is attached, so rmdir cannot delete it"; break; }
      _owl_listed "$p" || return
      _owl_rmdir_left "$p" "$k" && { _owl_rmdir_full "$l"; break; }
      gone[$k]=1 odd=1 del+=("$l") kind[$l]=d
      [[ $parents && $l == */* ]] || break
      p=${l%/*}; p=${p%"${p##*[!/]}"}; p=${p:-/}
    done
    [[ $why ]] && return
  done
}
_owl_rmdir_left() { # folder key : is anything left in it, once the ones before are gone?
  local f
  while IFS= read -r -d '' f; do [[ ${gone[${2%/}/$f]} ]] || return 0; done < <(find "${1/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
  return 1
}
_owl_rmdir_full() { if [[ $keep ]]; then note+=("$1 is not empty, so it stays"); else _owl_fails "$1 is not empty, so rmdir refuses it"; fi; }
