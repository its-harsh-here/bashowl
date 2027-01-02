# mkfifo: makes named pipes
# kind: 1
# options: -Z, -m 600, --mode=600, --context
# declined: --context=some
# folder: echo 'GET / 200' > a.log; mkdir old closed; ln -s nowhere lost; ln -s old link; chmod 0 closed
# examples:
#   $ mkfifo pipe
#   creates 1 file: pipe
#   $ mkfifo pipe old/pipe
#   creates 2 files: pipe  old/pipe
#   $ mkfifo pipe ./pipe
#   creates 1 file: pipe
#   ./pipe exists already
#   $ mkfifo link/pipe old/pipe
#   creates 1 file: link/pipe
#   old/pipe exists already
#   $ mkfifo a.log
#   a.log exists already
#   $ mkfifo lost
#   lost exists already
#   $ mkfifo nofolder/pipe
#   there is no folder nofolder
#   $ mkfifo pipe/
#   there is no folder pipe/
#   $ mkfifo "my pipe" -- -odd
#   creates 2 files: my pipe  -odd
#   $ mkfifo -m 4600 pipe
#   mkfifo takes only r, w and x in a mode
#   $ mkfifo -m 9 pipe
#   9 is not a mode, so mkfifo will refuse
#   $ mkfifo closed/pipe
#   no preview: you may not look inside closed

# _owl_new names... : files that must not be there yet, for mkfifo and mknod
_owl_new() {
  local a i=-1 real=(); local -A made=()
  _owl_real "$@" || return
  for a in "$@"; do
    (( i++ )); [[ $a ]] || { _owl_fails "a file needs a name"; continue; }
    if [[ -e $a || -L $a || ${made[${real[i]}]} && $a != */ ]]; then _owl_fails "$a exists already"; continue; fi
    _owl_hidden "$a" && return
    [[ $a == */ ]] && { _owl_fails "there is no folder $a"; continue; }
    [[ $a == */* && ! -d ${a%/*}/ ]] && { _owl_fails "there is no folder ${a%/*}"; continue; }
    make+=("$a") made[${real[i]}]=1
  done
}
_owl_new_mode() { # the mode after -m, for a file
  local new mc=(); [[ $opts == *m* ]] || return 0
  _owl_mode "${val[m]}" || { _owl_fails "${val[m]:-an empty word} is not a mode, so $cmd will refuse"; return 1; }
  _owl_umask_for || return; _owl_adjust 438 0 $mask; (( new <= 0777 )) || { _owl_fails "$cmd takes only r, w and x in a mode"; return 1; }
}

_owl_mkfifo() {
  _owl_load chmod || return
  local opts; local -A val=()
  _owl_all "$@" && _owl_options Zm: 'mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  (( ${#args[@]} )) || { last=fail; return; }
  _owl_new_mode || return; _owl_enough; _owl_new "${args[@]}"
}
