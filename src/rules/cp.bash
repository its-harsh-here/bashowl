# cp: copies files and folders
# kind: 1
# options: -a, -b, -d, -f, -H, -i, -l, -L, -n, -p, -P, -r, -R, -s, -S .bak, -t old, -T, -u, -v, -x, -Z, --archive, --attributes-only, --backup,
#     --backup=numbered, --context, --copy-contents, --debug, --dereference, --force, --interactive, --keep-directory-symlink, --link, --no-clobber, --no-dereference,
#     --no-preserve=mode, --no-target-directory, --one-file-system, --parents, --preserve, --preserve=mode, --recursive, --reflink=auto,
#     --remove-destination, --sparse=never, --strip-trailing-slashes, --suffix=.bak, --symbolic-link, --target-directory=old, --update, --update=none, --verbose
# declined: --reflink, --reflink=always, -n --backup
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub; echo x > old/a.log; echo 1 > 'my file'; ln -s a.log link; ln -s nowhere lost; touch -d 2020-01-01 b.log; echo 7 > tool; chmod 4755 tool
# examples:
#   $ cp a.log tool
#   tool will no longer run with the rights of its owner or group
#   overwrites 1 file (2 B): tool
#   $ cp a.log c.log
#   creates 1 file: c.log
#   $ cp a.log b.log
#   overwrites 1 file (11 B): b.log
#   $ cp a.log b.log old
#   overwrites 1 file (2 B): old/a.log
#   creates 1 file: old/b.log
#   $ cp 'my file' new
#   creates 1 file: new
#   $ cp -b a.log b.log
#   keeps the old b.log as b.log~
#   creates 1 file: b.log
#   $ cp -u b.log a.log
#   a.log is not older, so -u leaves it alone
#   $ cp -u a.log b.log
#   overwrites 1 file (11 B): b.log
#   $ cp -n a.log b.log
#   b.log exists, so -n leaves it alone
#   $ cp -r old new
#   creates 1 file and 2 folders: new  new/a.log  new/sub
#   $ cp old new
#   old is a folder, so cp skips it without -r
#   $ cp -r old/. new
#   creates 1 file and 2 folders: new  new/a.log  new/sub
#   $ cp --parents old/a.log old/sub
#   creates 1 file and 1 folder: old/sub/old  old/sub/old/a.log
#   $ cp -l a.log new
#   creates 1 file: new
#   $ cp -s a.log new
#   creates 1 link: new
#   $ cp -s a.log old/new
#   -s makes links to a relative name only in this folder, so cp will refuse
#   $ cp -P link new
#   creates 1 link: new
#   $ cp b.log link
#   overwrites 1 file (10 B): a.log
#   link is a link, so the file it points to changes
#   $ cp lost new
#   lost is a broken link, so cp cannot copy it
#   $ cp a.log lost
#   lost is a broken link, so cp will not write through it
#   $ cp -r old old/sub
#   no preview: this copies a folder into itself
#   $ cp a.log a.log
#   a.log and a.log are the same file
#   $ cp nofile old
#   nofile does not exist
#   $ cp a.log nofolder/
#   nofolder/ is not a folder, so cp will refuse
#   $ cp --attributes-only a.log b.log
#   b.log keeps its text, because of --attributes-only

_owl_cp() {
  _owl_load mv && _owl_getopt 'a/archive /attributes-only b/backup:: /copy-contents /debug d/ f/force H/ i/interactive l/link L/dereference n/no-clobber
    P/no-dereference p/ /preserve:: /no-preserve: /parents /path rR/recursive /reflink:: /remove-destination /sparse: /strip-trailing-slashes
    s/symbolic-link S:/suffix: t:/target-directory: T/no-target-directory u/update:: v/verbose /keep-directory-symlink x/one-file-system
    Z/context::' "$@" || return
  local lead= compare= copy_contents= mounted= mounts=() keeps= foreign= p; _owl_has '' copy-contents && copy_contents=1
  _owl_has '' context && [[ -e /sys/fs/selinux/enforce && "${flags[*]}" == *--context=* ]] && { why="--context is not covered yet"; return; }
  _owl_place cp
  [[ $keeps && ! $why ]] && (( me )) && for p in "${over[@]:n[1]}"; do      # a file that is written into keeps its owner, and only that one may do the rest
    [[ ! ${swap[$p]} ]] && ! _owl_owns "$p" && _owl_may w "$p" && { foreign=$p; break; }
  done
  [[ $foreign ]] && _owl_fails "$foreign belongs to someone else, so cp can't keep the permissions or dates there"
  [[ ! $why ]] && { (( me )) || { _owl_load chmod && _owl_weak; }; } && ! _owl_has '' attributes-only && ! _owl_keeps_mode && _owl_loses_rights
}
_owl_keeps_mode() { # do the copies get the permissions of the sources?
  local f keep=; for f in "${flags[@]}"; do
    case $f in --archive | -p | --preserve) keep=1 ;; --preserve=*) [[ $f == *[=,]@(m|a)* ]] && keep=1 ;; --no-preserve=*) [[ $f == *[=,]@(m|a)* ]] && keep= ;; esac
  done; [[ $keep ]]
}
