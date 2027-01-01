# sed: changes text, and with -i the files themselves
# kind: 1
# options: -i, -i.bak, -n, -E, -r, -s, -u, -z, -e s/x/y/, --in-place, --in-place=.bak, --expression s/x/y/, --expression=s/x/y/,
#     --quiet, --silent, --regexp-extended, --separate, --unbuffered, --null-data
# declined: -f script, -l 5, -b, --file=script, --line-length=5, --posix, --debug, --follow-symlinks, --sandbox, --binary
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; printf 'port=80\nhost=old\n' > app.conf
# examples:
#   $ sed -i s/old/new/ app.conf
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i s/GET/PUT/ a.log b.log
#   changes 2 lines in 2 files: a.log b.log
#     - GET / 200
#     + PUT / 200
#   $ sed -i.bak s/old/new/ app.conf
#   creates 1 file: app.conf.bak
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i 1d app.conf
#   changes 1 line in 1 file: app.conf
#     - port=80
#   $ sed -i s/nothing/x/ app.conf
#   $ sed s/old/new/ app.conf
#   $ sed 's/old/new/w c.log' app.conf
#   no preview: the script may touch other files or run commands
#   $ sed -i s/a/b/ nofile
#   nofile does not exist
#   $ sed -i s/a/b/ old
#   old is not a regular file, so sed stops there
#   $ sed -i s/a app.conf
#   no preview: sed would report an error, or the script touches other files
#   $ sed -i s/GET/PUT/ a.log a.log
#   no preview: a.log comes up twice here
#   $ sed -i 1q a.log b.log
#   no preview: a script with q may stop before the last file

_owl_sed() {
  (( $# )) || { last=fail; return; }; needs=folder
  local w f in_place= script= want= suffix= opts=() files=() d l n b keys=() i=0; local -A seen=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for f in "${reply[@]}"; do
      if [[ $want ]]; then opts+=("$f"); want= script=1
      elif [[ $f == --in-place ]]; then in_place=1
      elif [[ $f == --in-place=* ]]; then in_place=1 suffix=${f#*=}
      elif [[ $f == -e || $f == --expression ]]; then opts+=(-e); want=1
      elif [[ $f == --expression=* ]]; then opts+=("$f"); script=1
      elif [[ $f =~ ^-([nErsuz]*)i(.*)$ ]]; then in_place=1 suffix=${BASH_REMATCH[2]}; [[ ${BASH_REMATCH[1]} ]] && opts+=("-${BASH_REMATCH[1]}")
      elif [[ $f =~ ^-[nErsuz]+$ || $f == --@(quiet|silent|regexp-extended|separate|unbuffered|null-data) ]]; then opts+=("$f")
      elif [[ $f == -?* ]]; then why="$f is not covered yet"; return
      else files+=("$f"); fi
    done
  done
  [[ $script ]] || { opts+=(-e "${files[0]}"); script=${#files[@]} files=("${files[@]:1}"); }    # without -e the first name is the script, read after all options
  [[ $in_place ]] || { # without -i, only w and e in the script can change something
    last=unknown; [[ "${opts[*]}" == *[wWe]* && $(LC_ALL=C sed --sandbox "${opts[@]}" </dev/null 2>&1) == *sandbox* ]] && why="the script may touch other files or run commands"; return
  }; [[ $script ]] && (( ${#files[@]} )) || return
  [[ $suffix == *[*/]* ]] && { why="a backup name with * or / is not covered yet"; return; }
  sed --sandbox "${opts[@]}" </dev/null &>/dev/null || { why="sed would report an error, or the script touches other files"; return; }
  for f in "${opts[@]}"; do                                              # q and Q end sed for the files after this one too
    [[ $f =~ [qQ][[:space:]]*([0-9\;\}#]|$|$'\n') ]] || continue
    (( ${#files[@]} > 1 )) && { why="a script with q may stop before the last file"; return; }; [[ ${BASH_REMATCH[1]} == [0-9] ]] && last=maybe
  done
  args=("${files[@]}") what='the text of'; _owl_once "${files[@]:0:60}" || return
  for f in "${files[@]:0:60}"; do
    b=${keys[i++]}
    [[ ${seen[$b]} || $suffix && ${seen[$b$suffix]} ]] && { why="$f comes up twice here"; return; }
    seen[$b]=1; [[ $suffix ]] && seen[$b$suffix]=1
    [[ -e $f ]] || { _owl_missing "$f"; continue; }
    [[ -f $f ]] || { _owl_fails "$f is not a regular file, so sed stops there"; break; }
    [[ -r $f ]] || { why="you may not read $f"; return; }
    d=./; [[ $f == */* ]] && d=${f%/*}/; (( EUID )) && [[ ! $root && ! -w $d ]] && { why="you may not change what is in ${d%/}"; return; }
    if [[ $suffix ]]; then b=$f$suffix; if [[ -d $b ]]; then why="$b is a folder"; return; elif [[ -e $b ]]; then over+=("$b"); else make+=("$b"); fi; fi
    [[ -L $f ]] && { note+=("$f is a link; sed -i replaces it with a real file"); over+=("$f"); continue; }
    (( $(stat -c %s -- "$f") > 2000000 )) && { why="$f is too big to preview"; return; }
    type -P diff >/dev/null || { why="this needs diff, from the diffutils package"; return; }
    readarray -t d < <(diff --text --old-line-format='<%L' --new-line-format='>%L' --unchanged-line-format= -- "$f" <(sed --sandbox "${opts[@]}" -- "$f" 2>/dev/null))
    n=0
    for l in "${d[@]}"; do
      if [[ $l == '<'* ]]; then (( n++ )); [[ $sample || ${#old[@]} -gt 0 ]] || old=("${l#<}")
      elif [[ $l == '>'* ]]; then [[ $sample || ${#new[@]} -gt 0 ]] || new=("${l#>}"); fi
    done
    (( n )) || n=${#d[@]}; (( n )) || continue
    sample=1; chg+=("$f"); lines=$(( lines + n ))
  done
  (( ${#files[@]} > 60 )) && more=1
}
