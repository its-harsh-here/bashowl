# tee: writes what it reads into files
# kind: 1
# options: -a, -i, -p, --append, --ignore-interrupts
# declined: --output-error, --output-error=warn
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old
# examples:
#   $ echo hi | tee a.log
#   overwrites 1 file (10 B): a.log
#   $ echo hi | tee c.log
#   creates 1 file: c.log
#   $ echo hi | tee -a a.log
#   changes the end of 1 file (10 B): a.log
#   $ echo hi | tee a.log b.log c.log
#   overwrites 2 files (21 B): a.log  b.log
#   creates 1 file: c.log
#   $ echo hi | tee a.log ./a.log
#   overwrites 1 file (10 B): a.log
#   $ echo hi | tee old
#   old is a folder, so tee skips it
#   $ echo hi | tee nofolder/x
#   there is no folder nofolder, so tee skips it
#   $ echo hi | tee /dev/null
#   $ echo hi | tee
#   $ echo hi | tee --output-error a.log
#   no preview: --output-error is not covered yet

_owl_tee() { # something | tee [-a] file...
  _owl_words "$@" && _owl_only aip '--append|--ignore-interrupts' || return
  local f t l=() keys=()
  for f in "${args[@]}"; do
    (( me != EUID )) && [[ ! -e $f ]] && _owl_hidden "$f" && return
    [[ $f == */?(.) && ! -d $f ]] && { _owl_fails "there is no folder ${f%/*}, so tee skips it"; continue; }
    [[ -L $f ]] && { [[ -e $f ]] || { why="$f is a broken link"; return; }; f=$(realpath -- "$f"); f=${f#"$PWD"/}; }
    [[ $f != */* || -d ${f%/*}/ ]] || { _owl_fails "there is no folder ${f%/*}, so tee skips it"; continue; }
    l+=("$f")
  done
  [[ $why ]] && return; _owl_once "${l[@]}" || return
  for t in "${reply[@]}"; do
    if [[ -c $t || -p $t || -b $t ]]; then continue                     # /dev/null and friends: nothing to lose
    elif [[ -d $t ]]; then _owl_fails "$t is a folder, so tee skips it"
    elif [[ -e $t ]]; then if _owl_has a append; then chg+=("$t"); what='the end of'; else over+=("$t"); fi
    else make+=("$t"); fi
  done
}
