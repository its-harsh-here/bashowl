# mktemp: makes an empty file or folder with a name nobody else has
# kind: 1
# options: -d, -q, -u, -p old, --directory, --quiet, --dry-run, --tmpdir=old, --suffix=.log
# declined: none
# folder: mkdir old closed; chmod 0 closed
# examples:
#   $ mktemp new.XXXX
#   creates 1 file: new.XXXX
#   the last Xs become random letters
#   $ mktemp
#   creates 1 file: /tmp/tmp.XXXXXXXXXX
#   the last Xs become random letters
#   $ mktemp -d
#   creates 1 folder: /tmp/tmp.XXXXXXXXXX
#   the last Xs become random letters
#   $ mktemp -d old/new.XXXXXX
#   creates 1 folder: old/new.XXXXXX
#   the last Xs become random letters
#   $ mktemp -p old
#   creates 1 file: old/tmp.XXXXXXXXXX
#   the last Xs become random letters
#   $ mktemp -p old -d XXXX.d
#   creates 1 folder: old/XXXX.d
#   the last Xs become random letters
#   $ mktemp --suffix=.log new.XXX
#   creates 1 file: new.XXX.log
#   the last Xs become random letters
#   $ mktemp --suffix=.log new.XXX.txt
#   with --suffix, the name must end in X
#   $ mktemp newXX
#   mktemp needs at least three X in a row, in the last part of the name
#   $ mktemp new
#   mktemp needs at least three X in a row, in the last part of the name
#   $ mktemp nofolder/XXXX
#   there is no folder nofolder
#   $ mktemp -p old /tmp/XXXX
#   with a folder for it, the name may not start with /
#   $ mktemp -t old/XXXX
#   with -t, the name may not have a / in it
#   $ mktemp a.XXX b.XXX
#   mktemp takes only one name
#   $ mktemp "my XXXX"
#   creates 1 file: my XXXX
#   the last Xs become random letters
#   $ mktemp -u new.XXXX
#   $ TMPDIR=old mktemp
#   no preview: TMPDIR is set for this command only
#   $ mktemp closed/XXX
#   no preview: you may not look inside closed

_owl_mktemp() { # the letters that take the place of the last Xs are random, so the name is shown with its Xs
  local opts t d tmp=/tmp set= suffix f; local -A val=()
  _owl_all "$@" && _owl_options dp:qtu 'directory/d quiet/q dry-run/u suffix/s: tmpdir/p::' "${reply[@]}" || return
  (( ${#args[@]} < 2 )) || { _owl_fails "mktemp takes only one name"; return; }
  [[ " ${words[*]}" == *' TMPDIR='* ]] && { why="TMPDIR is set for this command only"; return; }
  [[ ${TMPDIR@a} == *x* && $TMPDIR ]] && tmp=$TMPDIR set=1
  if (( ${#args[@]} )); then t=${args[0]}; else t=tmp.XXXXXXXXXX; [[ $opts == *[pt]* ]] || opts+=p; fi
  if [[ $opts == *s* ]]; then suffix=${val[s]}; [[ $t == *X ]] || { _owl_fails "with --suffix, the name must end in X"; return; }
  else suffix=; [[ $t == *X* ]] && suffix=${t##*X}; t=${t%"$suffix"}; fi
  [[ $suffix != */* && $t == *XXX ]] || { _owl_fails "mktemp needs at least three X in a row, in the last part of the name"; return; }
  if [[ $opts == *t* ]]; then
    [[ $t != */* ]] || { _owl_fails "with -t, the name may not have a / in it"; return; }
    d=$tmp; [[ $set ]] || d=${val[p]-/tmp}
  elif [[ $opts == *p* ]]; then
    [[ $t != /* ]] || { _owl_fails "with a folder for it, the name may not start with /"; return; }
    d=${val[p]:-$tmp}
  else d=; fi
  [[ $scrub && $set && $opts == *[pt]* && ( $opts == *t* || ! ${val[p]} ) ]] && { why="$scrub may leave TMPDIR out"; return; }
  [[ $d ]] && t=${d%/}/$t
  [[ $opts == *u* ]] && return                                             # only prints a name
  f=$t$suffix
  _owl_hidden "$f" && return
  [[ $f == */* && ! -d ${f%/*}/ ]] && { _owl_fails "there is no folder ${f%/*}"; return; }
  make+=("$f"); [[ $opts == *d* ]] && kind[$f]=d
  note+=("the last Xs become random letters")
}
