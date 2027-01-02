# sed: changes text, and with -i the files themselves
# kind: 1
# options: -i, -i.bak, -n, -E, -r, -s, -u, -z, -b, -l 5, -e s/x/y/, --in-place, --in-place=.bak, --expression s/x/y/, --expression=s/x/y/,
#     --quiet, --silent, --regexp-extended, --separate, --unbuffered, --null-data, --zero-terminated, --binary, --line-length=5,
#     --posix, --debug, --follow-symlinks, --sandbox, --help, --version
# declined: -f /dev/stdin, --file=-
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; printf 'port=80\nhost=old\n' > app.conf; echo s/GET/PUT/ > put.sed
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
#   keeps the old app.conf as app.conf.bak
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i'old/*' s/old/new/ app.conf
#   keeps the old app.conf as old/app.conf
#   changes 1 line in 1 file: app.conf
#     - host=old
#     + host=new
#   $ sed -i -f put.sed a.log
#   changes 1 line in 1 file: a.log
#     - GET / 200
#     + PUT / 200
#   $ sed -i 1d app.conf
#   changes 1 line in 1 file: app.conf
#     - port=80
#   $ sed -i -n s/old/new/ app.conf
#   empties 1 file (17 B): app.conf
#   $ sed -i s/nothing/x/ app.conf
#   $ sed s/old/new/ app.conf
#   $ sed -n '/404/w found.txt' b.log
#   creates 1 file: found.txt
#   $ sed -n 'w a.log' a.log
#   a.log is emptied before sed reads it
#   overwrites 1 file (10 B): a.log
#   $ sed -i '1r put.sed' a.log
#   changes 1 line in 1 file: a.log
#     + s/GET/PUT/
#   $ sed -i s/a/b/ nofile
#   nofile does not exist
#   $ sed -i s/a/b/ old
#   old is not a regular file, so sed stops there
#   $ sed -i s/a app.conf
#   sed stops with an error: unterminated 's' command
#   $ sed -i s/GET/PUT/ a.log a.log
#   no preview: a.log comes up twice here
#   $ sed -i 1q app.conf b.log
#   changes 1 line in 1 file: app.conf
#     - host=old
#   sed stops at app.conf, so the files after it stay as they are
#   $ sed -i '1e date' a.log
#   no preview: this script runs other programs
#   $ sed -i 'R put.sed' a.log
#   no preview: bashowl cannot read this script, because of R

_owl_sed() {
  (( $# )) || { last=fail; return; }
  local f b d l n i at c s t out err code script= in_place= suffix= boxed= late= copy= follow= posix= runs= quits= odd= folder= ask=() how=() text=() files=() backs=() wrote=() reads=() keys=() real=() mounts=() nl=$'\n'; local -A seen=() is=()
  if ! _owl_getopt 'n/quiet /silent Er/regexp-extended s/separate u/unbuffered z/null-data /zero-terminated b/binary c/copy i::/in-place:: e:/expression: f:/file: l:/line-length: /posix /debug /sandbox /follow-symlinks' "$@"; then
    for f in "${flags[@]}"; do [[ $f == --file=* || $f == --expression=*[wW]* ]] && why="sed may write files before it finds the mistake in its options"; done; return
  fi
  for f in "${flags[@]}"; do                                             # ask has the options we pass on, and how and text the parts of the script
    case $f in
      --in-place*) in_place=1 suffix=; [[ $f == *=* ]] && suffix=${f#*=} ;;
      --copy) copy=1 ;; --binary | --debug) ;;                           # --debug only prints more
      --sandbox) boxed=1; [[ $script ]] && late=1 ;;
      --expression=*) script=1; how+=("${#ask[@]}"); text+=("${f#*=}"); ask+=("$f") ;;
      --file=*)
        script=1 f=${f#*=}; [[ $f == - || -e $f && ! -f $f && ! -d $f ]] && { why="the script comes from ${f/#-/the input}"; return; }
        _owl_read "$f" || (( me == EUID )) || { why="you may not read $f"; return; }
        how+=("${#ask[@]}"); text+=("<$f"); ask+=("--file=$f") ;;
      *) [[ $f == --follow-symlinks ]] && follow=1; [[ $f == --posix ]] && posix=1; ask+=("$f") ;;
    esac
  done
  files=("${args[@]}"); args=()
  if [[ ! $script ]]; then                                               # without -e or -f the first name is the script, read after all options
    (( ${#files[@]} )) || { _owl_fails "sed needs a script"; return; }
    how+=("${#ask[@]}"); text+=("${files[0]}"); ask+=("--expression=${files[0]}"); files=("${files[@]:1}"); late=
  fi
  if [[ $copy ]]; then if [[ $(command sed --help 2>/dev/null) == *--copy* ]]; then why="--copy is not covered yet"; else _owl_fails "sed here does not know --copy"; fi; return; fi
  [[ $in_place && $given =~ \ (LC_[A-Z]*|LANG|LANGUAGE|POSIXLY_CORRECT)\  ]] && { why="${BASH_REMATCH[1]} is set just for this command"; return; }

  # The script itself. With --sandbox sed refuses everything that runs programs or touches files, so reading the script with it is safe
  err=$(LANGUAGE=en command timeout --foreground 1 sed --sandbox "${ask[@]}" 2>&1 >/dev/null </dev/null); code=$?
  (( code >= 124 )) && { why="this script could not be tried out"; return; }
  [[ $err == *sandbox* && $err != *"disabled in sandbox mode"* ]] && { why="bashowl does not know this version of sed"; return; }
  if (( code )) && [[ $err != *"disabled in sandbox mode"* ]]; then
    for s in "${text[@]:0:${#text[@]}-1}"; do [[ $s == \<* || $s == *[wW]* ]] && { why="sed may write files before it finds the mistake in the script"; return; }; done
    err=${err%%"$nl"*}; err=${err#sed: }; [[ $err =~ ^(-e\ expression\ .[0-9]+,\ char|file\ .*\ line)\ [0-9]+:\ (.*) ]] && err=${BASH_REMATCH[2]}; _owl_fails "sed stops with an error: ${err//\`/\'}"; return
  fi
  if (( code )) && [[ $boxed ]]; then
    if [[ $late ]]; then why="--sandbox after a part of the script is not covered yet"; else _owl_fails "--sandbox forbids what this script does with files or programs"; fi; return
  fi
  (( ! code )) && [[ ! $in_place ]] && { _owl_sed_reads; return; }       # it only prints
  c=; (( ${#files[@]} > 1 )) && for i in "${!text[@]}"; do [[ ${text[i]} == *[qQ]* || ${text[i]} == \<* ]] && c=1; done
  if (( code )) || [[ $c ]]; then                                        # so read it ourselves, for the files it names and for q
    for i in "${!text[@]}"; do
      s=${text[i]}
      if [[ $s == \<* ]]; then
        f=${s#<}; (( $(stat -Lc %s -- "$f") <= 20000 )) && ! IFS= read -r -d '' s < "$f" || { why="$f is too long to read"; return; }; s=${s%"$nl"}
      fi
      (( ${#s} <= 20000 )) && _owl_sed_read "$s" && [[ ! $odd ]] || { [[ $runs ]] && why="this script runs other programs"; why=${why:-"bashowl cannot read this script${odd:+, because of $odd}"}; return; }
      ask[how[i]]="--expression=$out"
    done
    [[ $runs ]] && { why="this script runs other programs"; return; }
    command timeout --foreground 1 sed --sandbox "${ask[@]}" </dev/null &>/dev/null; (( $? == 0 || $? == 77 )) || { why="bashowl cannot read this script"; return; }
  fi
  if (( ${#wrote[@]} )); then
    _owl_opens "${wrote[@]}" || return; _owl_real "${wrote[@]}" || return; for f in "${real[@]}"; do is[$f]=w; done
  fi
  if [[ ! $in_place ]]; then
    _owl_sed_reads; args=("${wrote[@]}"); _owl_real "${files[@]:0:60}" || return
    for i in "${!real[@]}"; do [[ ${is[${real[i]}]} && -e ${files[i]} ]] && warn+=("${files[i]} is emptied before sed reads it"); done
    return
  fi

  (( ${#files[@]} )) || { _owl_fails "sed -i needs the name of a file"; return; }
  (( ${#files[@]} > 60 )) && { more=1 last=maybe; files=("${files[@]:0:60}"); }; args=("${files[@]}" "${wrote[@]}"); n=${#files[@]}
  if [[ $suffix ]]; then for f in "${files[@]}"; do                       # a * stands for the whole name, as it was written
    if [[ $suffix == *\** ]]; then [[ $follow && -L $f ]] && { why="a backup name with * for a link is not covered yet"; return; }; backs+=("${suffix//\*/"$f"}")
    elif [[ $follow && -L $f && -e $f ]]; then b=$(realpath -- "$f"); backs+=("${b#"$PWD"/}$suffix")
    else backs+=("$f$suffix"); fi
  done; fi
  _owl_real "${files[@]}" "${wrote[@]}" "${reads[@]}" || return
  for (( i = 0; i < ${#real[@]}; i++ )); do                              # sed would read what it has just written
    f=${real[i]}; (( i < n )) && { [[ ${is[$f]} == w ]] && { why="the script writes to ${files[i]} too"; return; }; (( n > 1 )) && is[$f]=f; [[ $suffix ]] && is[$f$suffix]=f; }
    (( i >= n + ${#wrote[@]} )) && [[ ${is[$f]} ]] && { why="sed reads and changes ${f##*/}"; return; }
  done
  _owl_once "${files[@]}" "${backs[@]}" "${wrote[@]}" "${reads[@]}" || return
  [[ $follow ]] && keys=("${real[@]:0:n}" "${keys[@]:n}")
  for (( i = 0; i < ${#keys[@]}; i++ )); do
    b=${keys[i]}; (( i < n + ${#backs[@]} )) || { [[ ${seen[/$b]} ]] && { why="${b##*/} comes up twice here"; return; }; continue; }
    [[ ${seen[/$b]} ]] && { if (( i < n )); then why="${files[i]} comes up twice here"; else why="${backs[i-n]} comes up twice here"; fi; return; }; seen[/$b]=1
  done

  _owl_load rm && _owl_mounts
  for (( at = 0; at < n; at++ )); do
    f=${files[at]} s=$f
    [[ $follow && ! -e $f ]] && { _owl_hidden "$f" && return; _owl_fails "$f does not exist, so sed stops there"; break; }
    [[ -e $f ]] || { _owl_missing "$f"; [[ $why ]] && return; continue; }
    [[ -f $f ]] || { _owl_fails "$f is not a regular file, so sed stops there"; break; }
    _owl_read "$f"; case $? in 1) _owl_fails "you may not read $f, so sed skips it"; continue ;; 2) why="you may not read $f"; return ;; esac
    [[ $follow && -L $f ]] && { f=$(realpath -- "$f"); f=${f#"$PWD"/}; }
    d=.; [[ $f == */* ]] && d=${f%/*} && d=${d:-/}; _owl_may wx "$d" || { why="you may not change what is in $d"; return; }
    if [[ $suffix ]]; then
      b=${backs[at]} t=.; [[ $b == */* ]] && t=${b%/*} && t=${t:-/}
      if [[ ! -d $t || -d $b ]]; then
        (( me != EUID )) && _owl_hidden "$t" && return
        if [[ -d $b ]]; then err="$b is a folder"; else err="there is no folder $t for the old version"; fi; _owl_fails "$err, so sed stops there"; break
      fi
      _owl_mounted "$b" && { _owl_fails "$b is attached from somewhere else, so sed cannot replace it and stops there"; break; }
      [[ $t == "$d" || $(stat -Lc %d -- "$t") == "$(stat -Lc %d -- "$d")" ]] || { why="$t is on another disk"; return; }
    fi
    _owl_mounted "$f" && { _owl_fails "$f is attached from somewhere else, so sed cannot replace it and stops there"; break; }   # as /etc/hosts in a container
    (( $(stat -Lc %s -- "$f") > 2000000 )) && { why="$f is too big to preview"; return; }
    type -P diff >/dev/null || { why="this needs diff, from the diffutils package"; return; }
    [[ $s == - ]] && s=./-
    readarray -t d < <(ulimit -v 1000000; command timeout --foreground 1 sed --sandbox "${ask[@]}" -- "$s" 2>/dev/null </dev/null | command head -c 9000000 |
      diff --text --old-line-format='<%L' --new-line-format='>%L' --unchanged-line-format= -- "${f/#-/./-}" - 2>/dev/null; printf '%s\n' "$nl${PIPESTATUS[*]}")
    l=(${d[-1]}); unset 'd[-1]'; (( ${#d[@]} )) && [[ ! ${d[-1]} ]] && unset 'd[-1]'
    case ${l[0]} in 124) why="this script takes too long to try out"; return ;; 4 | 12[5-9] | 1[3-9][0-9]) why="this script could not be tried out"; return ;; esac
    (( l[2] < 2 )) || { why="$f could not be compared"; return; }
    if [[ $suffix ]]; then [[ -e $b && ! -L $f && ! -L $b && $f -ef $b ]] || { [[ -e $b || -L $b ]] && over+=("$b") swap[$b]=1; }; back+=("$f" "$b"); fi
    who=; (( me )) && ! _owl_owns "$f" && who=${login:-you} && note+=("$f will belong to $who afterwards, because sed -i writes a new file")
    swap[$f]=1
    if [[ -L $f ]]; then note+=("$f is a link; sed -i replaces it with a real file"); over+=("$f")
    else
      s=; (( ${#d[@]} )) && printf -v s %.1s "${d[@]}"                       # < for each old line, > for each new one
      t=${s//[!<]/} c=${#t} t=; [[ $s == *'>'* ]] && t=1
      if [[ ! $sample ]]; then
        (( c )) && { err=${s%%<*}; old=("${d[${#err}]#<}"); }; [[ $t ]] && { err=${s%%>*}; new=("${d[${#err}]#>}"); }
      fi
      if [[ ! $t ]] && (( c && c == $(LC_ALL=C command grep -ac '' -- "$f") )); then
        [[ $sample ]] || old=() new=(); chg+=("$f") what=empties; _owl_mark
      elif (( ${#d[@]} )); then
        sample=1; chg+=("$f") what='the text of'; _owl_mark; (( lines += c ? c : ${#d[@]} ))
        (( ${#d[@]} == 2 )) && [[ ${d[0]#<} == "${d[1]#>}" ]] && note+=("only the line break at the end of $f changes")
      elif [[ $who ]]; then chg+=("$f") what='the owner of'; _owl_mark; fi
    fi
    if (( l[0] )); then                                                  # q ended it here, for the files after this one too
      if (( l[0] != 77 || ! quits )); then last=fail; elif [[ $last != ok ]]; then last=maybe; fi
      (( at + 1 < n )) && note+=("sed stops at $f, so the files after it stay as they are"); break
    fi
  done
}

_owl_sed_reads() { # without -i: does it end with an error? An exit code of its own after q is only known once it runs
  local f w; for f in "${text[@]}"; do [[ $f == \<* || $f =~ [qQ][[:blank:]]*0*[1-9] ]] && last=maybe; done; [[ $folder ]] && last=maybe
  w=; for f in "${text[@]}"; do [[ $f == \<* || $f == *[qQ]* ]] && w=1; done   # q may end sed before it gets to a missing file
  for f in "${files[@]}"; do
    [[ -e $f || -L $f || $f == */ ]] || (( ! ${#wrote[@]} )) || { _owl_real "$f" || return; [[ ${is[$real]} ]] && continue; }   # w has made it by then
    [[ $f == - || -p $f || -c $f ]] || { [[ -f $f ]] && _owl_may r "$f"; } || { last=fail; [[ $w || -d $f && $f != "${files[0]}" ]] && last=maybe; [[ $last == maybe ]] && break; }
  done                                                                   # and with $, a folder can pass for an empty file
}
# Reads a script the way sed does. out gets the same script without the commands that touch files: w and W are left out, and r FILE
# becomes the text of that file. q gets an exit code of its own, so that we see when it ends sed. Fails when it is not sure.
_owl_sed_read() {
  local s=$1 c n t name=$'^.[[:blank:]]*([^\n]+)' words=$'^([^\\\\\n]|\\\\.)*'; out=
  while :; do
    [[ $s =~ ^([[:space:]\;]|\#[^$nl]*)+ ]] && _owl_sed_take; [[ $s ]] || return 0
    for n in 1 2; do                                                     # the lines it is for: 2, $, /x/, \,x, and 1~2, +3 or ~4
      if [[ $s =~ ^[[:blank:]]*([0-9]+([[:blank:]]*~[[:blank:]]*[0-9]*)?|\$|[+~][0-9]+) ]]; then _owl_sed_take
      elif [[ $s =~ ^[[:blank:]]*(/|\\.) ]]; then c=${BASH_REMATCH[0]: -1}; _owl_sed_take; _owl_sed_until "$c" 1 || return
      else break; fi
      [[ $s =~ ^[[:blank:]IM]+ ]] && _owl_sed_take; [[ $s =~ ^, ]] || break; _owl_sed_take
    done
    [[ $s =~ ^[[:space:]!]+ ]] && _owl_sed_take
    case $s in
      '') return 1 ;;
      [{}=dDgGhHnNpPxzF]*) [[ $s =~ ^. ]]; _owl_sed_take ;;
      [:btTvlL]*) [[ $s =~ ^.[[:blank:]]*[^[:space:]\;]* ]]; _owl_sed_take ;;
      [qQ]*)
        [[ $s =~ ^.[[:blank:]]*([0-9]*) ]]; s=${s:${#BASH_REMATCH}} c=${BASH_REMATCH:0:1} n=${BASH_REMATCH[1]} quits=1
        case $n in *[!0]*) (( 10#$n % 256 == 77 )) && odd=q$n; out+=$c$n ;; *) out+=${c}77 ;; esac ;;
      [aic]*) [[ $s =~ $words ]]; t=${BASH_REMATCH[0]}; _owl_sed_take; [[ $s != \\* && ! $t =~ ^.[[:blank:]]*(\\[[:space:]]*)?$ ]] || return ;;   # or the text is in the next -e
      [rRwW]*)
        [[ $s =~ $name ]] || return; c=${s:0:1} s=${s:${#BASH_REMATCH}} t=${BASH_REMATCH[1]}
        case $c in
          w | W) wrote+=("$t"); out+='{}' ;;
          R) [[ -d $t ]] && folder=1; [[ $in_place ]] && odd=R; out+='{}' ;;
          r) _owl_sed_text "$t" || return ;;
        esac ;;
      e*) runs=1; return 1 ;;
      [sy]*)
        c=${s:1:1}; [[ $c && $c != [\\$nl] ]] || return; n=; [[ $s == s* ]] && n=1; out+=${s:0:2} s=${s:2}
        _owl_sed_until "$c" $n && _owl_sed_until "$c" || return; [[ $n ]] || continue
        [[ $s =~ ^[[:blank:]gpiImMe0-9]* ]]; [[ $BASH_REMATCH == *e* ]] && { runs=1; return 1; }; _owl_sed_take
        [[ $s == w* ]] && { [[ $s =~ $name ]] || return; s=${s:${#BASH_REMATCH}}; wrote+=("${BASH_REMATCH[1]}"); } ;;
      *) return 1 ;;
    esac
  done
}
_owl_sed_take() { out+=${BASH_REMATCH[0]} s=${s:${#BASH_REMATCH[0]}}; }
_owl_sed_until() { # character, and 1 in a regular expression, where [/] is not the end : moves on behind it
  local set='^\[\^?\]?([^][]|\[[:.=][^]:.=]*[:.=]\]|\[)*\]'
  while [[ $s ]]; do
    if [[ ${s:0:1} == "$1" ]]; then out+=$1 s=${s:1}; return 0
    elif [[ $s == \\* ]]; then out+=${s:0:2} s=${s:2}
    elif [[ $2 && $s =~ $set ]]; then _owl_sed_take
    elif [[ $s == "$nl"* ]]; then return 1
    else out+=${s:0:1} s=${s:1}; fi
  done
  return 1
}
_owl_sed_text() { # file : r adds its text, as a does. Without -i that changes nothing
  local t; [[ -d $1 ]] && folder=1; [[ $in_place && $1 != /dev/stderr ]] || { out+='{}'; return; }
  [[ -e $1 || -L $1 ]] || { _owl_hidden "$1" && return 1; out+='{}'; return; }
  [[ -f $1 ]] && _owl_read "$1" && (( $(stat -Lc %s -- "$1") < 100000 )) || { odd="what it reads from $1"; return 1; }
  reads+=("$1"); IFS= read -r -d '' t < "$1" && { odd="what it reads from $1"; return 1; }
  [[ $t ]] || { out+='{}'; return; }; [[ $t == *"$nl" ]] || { odd="$1, which has no line break at its end"; return 1; }
  t=${t%"$nl"} t=${t//\\/\\\\}; out+="a\\$nl${t//"$nl"/\\$nl}"
}
