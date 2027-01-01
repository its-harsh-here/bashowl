# uncompress: unpacks files that compress or gzip made. On most systems it is gunzip under another name
# kind: 1
# options: -c, -f, -k, -q, -v, --stdout, --force, --keep
# declined: -S x
# folder: for x in a b c; do echo $x > $x; gzip $x; done; echo new > b; mv c.gz c.Z; echo 1 > plain
# examples:
#   $ uncompress a.gz
#   deletes 1 file (24 B): a.gz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ uncompress c.Z
#   deletes 1 file (24 B): c.Z
#   creates 1 file: c
#   the new file holds what was in the old one
#   $ uncompress -f b
#   b does not end in .gz, so uncompress skips it
#   $ uncompress -f b.gz
#   deletes 1 file (24 B): b.gz
#   overwrites 1 file (4 B): b
#   the new file holds what was in the old one
#   $ uncompress nofile
#   nofile does not exist

_owl_uncompress() {
  local un_=1 p; p=$(type -P uncompress)
  [[ $p ]] && ! LC_ALL=C command grep -aq 'exec .*gzip.* -d' -- "$p" && { why="bashowl does not know this version of uncompress"; return; }
  _owl_load gzip && _owl_gzip "$@"
}
