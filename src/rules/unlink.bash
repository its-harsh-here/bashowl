# unlink: deletes one file
# kind: 1
# options: --help, --version
# declined: none
# folder: echo 'GET / 200' > a.log; echo x > b.log; mkdir old; ln -s old link; ln -s nowhere lost; echo x > 'my file'; echo x > ./-odd
# examples:
#   $ unlink a.log
#   deletes 1 file (10 B): a.log
#   $ unlink 'my file'
#   deletes 1 file (2 B): my file
#   $ unlink link
#   deletes 1 file (3 B): link
#   $ unlink lost
#   deletes 1 file (7 B): lost
#   $ unlink -- -odd
#   deletes 1 file (2 B): -odd
#   $ unlink old
#   old is a folder, so unlink refuses it
#   $ unlink a.log b.log
#   unlink takes only one name
#   $ unlink nofile
#   nofile does not exist
#   $ unlink link/
#   link/ is a folder, so unlink refuses it
#   $ unlink $(ls)
#   no preview: $(ls) is only known once it runs

_owl_unlink() {
  _owl_getopt '' "$@" || return
  local p=${args[0]} mounts=()
  (( ${#args[@]} )) || { last=fail; return; }
  (( ${#args[@]} == 1 )) || { _owl_fails "unlink takes only one name"; return; }
  if [[ ! -e $p && ! -L $p ]]; then _owl_missing "$p"
  elif [[ -d $p && ! -L $p ]]; then _owl_fails "$p is a folder, so unlink refuses it"
  elif _owl_load rm && _owl_mounts && _owl_mounted "$p"; then _owl_fails "$p is attached from somewhere else, so unlink cannot delete it"
  else flat=1; _owl_under "$p"; flat=; del+=("$p"); fi
}
