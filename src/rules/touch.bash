# touch: makes empty files, or sets the time of files that are there
# kind: 1
# options: -a, -c, -f, -h, -m, -d yesterday, -r b.log, -t 202001311200, --no-create, --date=yesterday, --no-dereference,
#     --reference=b.log, --time=atime
# declined: -t 01010101 -t 01010102, -t 202001311200.60
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old closed; ln -s a.log link; ln -s old/new lost; chmod 0 closed
# examples:
#   $ touch a.log
#   changes the time of 1 file (10 B): a.log
#   $ touch new
#   creates 1 file: new
#   $ touch a.log new ./new
#   creates 1 file: new
#   changes the time of 1 file (10 B): a.log
#   $ touch .//new
#   creates 1 file: new
#   $ touch "my file" -- -odd
#   creates 2 files: my file  -odd
#   $ touch -c new a.log
#   changes the time of 1 file (10 B): a.log
#   $ touch link
#   changes the time of 1 file (10 B): a.log
#   $ touch -h link
#   changes the time of 1 file (5 B): link
#   $ touch lost
#   creates 1 file: old/new
#   $ touch old
#   changes the time of 1 folder: old
#   $ touch *.txt
#   creates 1 file: *.txt
#   nothing matches *.txt, so that becomes the name
#   $ touch nofolder/x
#   there is no folder nofolder
#   $ touch a.log/x
#   there is no folder a.log
#   $ touch new/
#   there is no folder new/
#   $ touch -d "next friday" a.log
#   changes the time of 1 file (10 B): a.log
#   $ touch -d soon a.log
#   touch cannot read the time soon
#   $ touch -t 02301200 a.log
#   there is no such time as 02301200
#   $ touch -r nofile a.log
#   nofile does not exist
#   $ touch closed/x
#   no preview: you may not look inside closed
#   $ touch -m /etc/passwd
#   /etc/passwd belongs to someone else, so touch will refuse it
#   $ touch -r a.log a.log

# _owl_target NAME REAL : the file that opening this name would lead to, into f: REAL for a link. Sets fresh when it would be a new file, and
# fails with a note when it can't be. made holds what the same command has made by then.
_owl_target() {
  local d; f=$1 fresh=
  if [[ -L $1 ]]; then f=${2#"$PWD"/}; [[ -L $f ]] && { _owl_fails "$1 is a link that leads in a circle"; return 1; }; fi
  [[ ! -e $f ]] || return 0
  [[ $1 ]] || { _owl_missing "$1"; return 1; }; _owl_hidden "$1" && return 1; _owl_hidden "$f" && return 1
  [[ $f == */ ]] && { _owl_fails "there is no folder $1"; return 1; }
  if [[ $f == */* && ! -d ${f%/*}/ ]]; then _owl_fails "there is no folder ${f%/*}"; return 1; fi
  fresh=1; [[ $1 == *[*?]* ]] && note+=("nothing matches $1, so that becomes the name"); return 0
}
_owl_blocked() { # name : with -c a missing name is fine, but not when a file stands where a folder should be
  local d=$1; while [[ ! -e $d && $d == */* ]]; do d=${d%/*}; done; [[ -e $d && ! -d $d ]] && _owl_fails "$d is not a folder"
}

_owl_touch() {
  needs=checked
  local a f fresh w i=-1 l=() opts both= at= real=() keys=(); local -A val=() made=()
  _owl_all "$@" && _owl_options acd:fhmr:t: 'no-create/c date/d: no-dereference/h reference/r: time/T:' "${reply[@]}" || return
  _owl_twice t || _owl_twice T && return
  (( ${#args[@]} )) || { last=fail; return; }
  if [[ $opts == *T* ]]; then
    w=${val[T]}; case $w in ?*) for a in access/a atime/a use/a modify/m mtime/m; do [[ $a == "$w"* ]] && { opts+=${a#*/}; w=; break; }; done ;; esac
    [[ $w || ! ${val[T]} ]] && { _owl_fails "touch does not know --time=${val[T]}"; return; }
  fi
  if [[ $opts == *t* ]]; then
    [[ $opts == *[dr]* ]] && { _owl_fails "touch takes only one of -t, -d and -r"; return; }
    w=${val[t]}; [[ $w =~ ^([0-9]{8}|[0-9]{10}|[0-9]{12})(\.[0-9]{2})?$ ]] || { _owl_fails "touch cannot read the time $w"; return; }
    a=${BASH_REMATCH[1]} w=${BASH_REMATCH[2]#.}; w=${w:-00}; (( 10#$w > 59 )) && { why="a time with $w seconds is not covered yet"; return; }
    case ${#a} in 8) printf -v a '%(%Y)T%s' -1 "$a" ;; 10) if (( 10#${a:0:2} < 69 )); then a=20$a; else a=19$a; fi ;; esac
    command date -d "${a:0:4}-${a:4:2}-${a:6:2} ${a:8:2}:${a:10:2}:$w" &>/dev/null || { _owl_fails "there is no such time as ${val[t]}"; return; }
  elif [[ $opts == *r* ]]; then
    a=${val[r]}; if [[ $opts == *h* && -L $a ]]; then :; elif [[ ! -e $a ]]; then _owl_missing "$a"; return; elif [[ $opts != *d* ]]; then at=$a; fi
  fi
  [[ $opts == *d* ]] && { command date -d "${val[d]}" &>/dev/null || { _owl_fails "touch cannot read the time ${val[d]:-in an empty word}"; return; }; }
  [[ $opts == *[dtr]* ]] || { [[ $opts == *a* && $opts != *m* || $opts == *m* && $opts != *a* ]] || both=1; }   # both times, to now
  _owl_enough; _owl_real "${args[@]}" || return
  for a in "${args[@]}"; do
    (( i++ )); [[ $a == - ]] && { [[ $as ]] && last=maybe; continue; }                                              # this means the output, mostly the terminal
    if [[ $opts == *h* ]]; then
      f=$a fresh=; [[ -e $a || -L $a ]] || { _owl_hidden "$a" && return; [[ $opts == *c* ]] || _owl_missing "$a"; continue; }
    elif [[ $opts == *c* && ! -e $a ]]; then _owl_hidden "$a" && return; _owl_blocked "$a"; continue
    elif [[ -e $a && ! -L $a ]]; then f=$a fresh=                          # the same as _owl_target says, but faster
    else _owl_target "$a" "${real[i]}" || { [[ $why ]] && return; continue; }; fi
    if [[ $fresh ]]; then [[ ${made[${real[i]}]} ]] || make+=("$f"); made[${real[i]}]=1; continue; fi
    if (( me )) || { _owl_load chmod && _owl_weak; }; then
      [[ $opts == *h* && -L $f ]] && (( ! me )) && [[ $(stat -c %u -- "$f") == 65534 ]] && { why="this container may not know who owns $f"; return; }
      if [[ $opts == *h* && -L $f ]]; then w=; (( ! me )) || [[ $(stat -c %u -- "$f") == "$me" ]] && w=1; elif _owl_owns "$f"; then w=1; else w=; [[ $both ]] && _owl_may w "$f" && w=1; fi
      [[ $w ]] || { _owl_fails "$f belongs to someone else, so touch will refuse it"; continue; }
    fi
    if [[ ! -L $f ]] && ! _owl_may w "$f" && [[ ! $why ]] && (( ! me || 8#$(stat -c %a -- "$f") & 0200 )); then why="$f cannot be changed: its disk is read-only, or the file is locked"; return; fi
    [[ $at && $at -ef $f && $opts != *h* || ${made[${real[i]}]} ]] || l+=("$f")
    [[ $opts == *h* ]] || made[${real[i]}]=1
  done
  [[ $opts == *h* ]] && { _owl_once "${l[@]}" || return; l=("${reply[@]}"); }
  chg+=("${l[@]}") what='the time of'
}
