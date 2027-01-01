# truncate: cuts files off, or makes them longer
# kind: 1
# options: -c, -s 9, -r b.log, --no-create, --size=9, --size=+1K, --reference=b.log
# declined: -o, --io-blocks, -s 99T
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; cp b.log c.log; mkdir old closed; ln -s a.log link; ln -s nowhere lost; echo 1 > 'my file'; cp a.log tool; chmod 4755 tool; chmod 444 c.log; chmod 0 closed
# examples:
#   $ truncate -r b.log a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s 4 a.log
#   cuts 6 B off the end of 1 file: a.log
#   $ truncate -s 0 a.log
#   empties 1 file (10 B): a.log
#   $ truncate -s 4 a.log b.log new
#   creates 1 file: new
#   cuts 13 B off the end of 2 files: a.log  b.log
#   $ truncate -s 1M a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s +5 a.log ./a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s -100 "my file"
#   empties 1 file (2 B): my file
#   $ truncate -s "<10" a.log b.log
#   cuts 1 B off the end of 1 file: b.log
#   $ truncate -s %4 a.log
#   changes the length of 1 file (10 B): a.log
#   $ truncate -s 10 tool
#   tool will no longer run with the rights of its owner or group
#   changes permissions on 1 file (10 B): tool
#   $ truncate -s 0 link
#   empties 1 file (10 B): a.log
#   $ truncate -s 0 lost
#   creates 1 file: nowhere
#   $ truncate -c -s 0 new
#   $ truncate -s 0 old
#   old is a folder, so truncate skips it
#   $ truncate -s 5x a.log
#   5x is not a size, so truncate will refuse
#   $ truncate -s 0 nofolder/x
#   there is no folder nofolder
#   $ truncate -s 0 *.txt
#   creates 1 file: *.txt
#   nothing matches *.txt, so that becomes the name
#   $ truncate -s 0 c.log
#   no preview: you may not change c.log
#   $ truncate -s 0 closed/x
#   no preview: you may not look inside closed
#   $ truncate -s 0

_owl_size() { # a size such as 10, 4K or 2MB into size
  local n m=1 b=1024 u i; [[ $1 =~ ^[[:space:]]*([+-]?)([0-9]*)(([EGKMPQRTYZgkmt])(B|D|iB)?)?$ && ( ${BASH_REMATCH[2]} || ${BASH_REMATCH[4]} && ! ${BASH_REMATCH[1]} ) ]] || return
  n=${BASH_REMATCH[2]:-1} u=${BASH_REMATCH[4]^}; [[ ${BASH_REMATCH[5]} == [BD] ]] && b=1000
  n=${n#"${n%%[!0]*}"}; n=${n:-0}
  (( ${#n} < 16 )) || { why="a size of $1 is not covered yet"; return 1; }
  if [[ $u ]]; then
    i=KMGTPEZYRQ; i=${i%%"$u"*}; (( ${#i} < 4 )) || { why="a size of $1 is not covered yet"; return 1; }
    m=$(( b ** (${#i} + 1) ))
  fi
  (( n <= (1 << 44) / m )) || { why="a size of $1 is not covered yet"; return 1; }   # not every disk can hold files of 16 TB
  size=$(( n * m ))
}
_owl_truncate() {
  _owl_load touch || return
  local w f fresh op= size= base= old new i=-1 j=0 ino opts real=() facts=() there=() keep=() cut=0 human
  local -A val=() now=() first=() name=() drop=(); local order=() m g dropped=0 drops= groups=
  _owl_all "$@" && _owl_options cor:s: 'no-create/c io-blocks/o reference/r: size/s:' "${reply[@]}" || return
  _owl_twice s && return
  [[ $opts == *o* ]] && { why="--io-blocks is not covered yet"; return; }
  [[ $opts == *[rs]* && ${#args[@]} -gt 0 ]] || { last=fail; return; }
  if [[ $opts == *s* ]]; then
    w=${val[s]}; w=${w#"${w%%[![:space:]]*}"}
    case $w in ['<>/%']*) op=${w:0:1} w=${w:1}; w=${w#"${w%%[![:space:]]*}"}; [[ $w == [-+]* ]] && w=! ;; [-+]*) op=${w:0:1} ;; esac
    _owl_size "$w" || { [[ $why ]] || _owl_fails "${val[s]:-an empty word} is not a size, so truncate will refuse"; return; }
    [[ $op == [/%] && $size == 0 ]] && { _owl_fails "truncate cannot divide by 0"; return; }
  fi
  if [[ $opts == *r* ]]; then
    [[ $opts == *s* && ! $op ]] && { _owl_fails "with --reference, truncate needs a size that starts with + - < > / or %"; return; }
    w=${val[r]}; [[ -e $w ]] || { _owl_missing "$w"; return; }; [[ -f $w ]] || { why="$w is not a regular file"; return; }
    base=$(stat -L -c %s -- "$w"); [[ $op ]] || size=$base
  fi
  _owl_enough; _owl_real "${args[@]}" || return
  for w in "${args[@]}"; do [[ -f $w ]] && there+=("$w"); done
  (( ${#there[@]} )) && readarray -t facts < <(stat -L -c '%d:%i %s %a %g' -- "${there[@]}" 2>/dev/null)
  for w in "${args[@]}"; do
    (( i++ )); [[ $opts == *c* && ! -e $w ]] && { _owl_hidden "$w" && return; _owl_blocked "$w"; continue; }
    if [[ -e $w && ! -L $w ]]; then f=$w fresh=; else _owl_target "$w" "${real[i]}" || { [[ $why ]] && return; continue; }; fi
    if [[ $fresh ]]; then ino=${real[i]} old=0
    elif [[ -d $f ]]; then _owl_fails "$f is a folder, so truncate skips it"; continue
    elif [[ ! -f $f ]]; then _owl_fails "$f is not a regular file, so truncate skips it"; continue
    elif [[ ! -w $f && ! $sudo ]]; then why="you may not change $f"; return
    else
      read -r ino old m g <<< "${facts[j++]}"; m=$(( 8#$m ))
      if (( m & 06000 )); then                                            # Linux takes these bits away, even when the length stays the same
        _owl_load chmod || return; w=3; [[ ! $root ]] && (( EUID )) || { _owl_can 4; w=$?; }
        if (( ! w )); then :                                               # but not when root writes, outside some containers
        elif (( m & 04000 || (m & 02010) == 02010 )); then drop[$ino]=1
        elif (( w == 2 )) || { (( w == 3 )) && ! _owl_member "$g"; }; then why="$f belongs to a group you are not in"; return; fi
      fi
    fi
    if [[ ! ${first[$ino]} ]]; then order+=("$ino") name[$ino]=$f first[$ino]=$old; [[ $fresh ]] && first[$ino]=new; fi
    old=${now[$ino]:-$old}; (( ${#base} )) && old=$base
    case $op in
      '') new=$size ;; +) new=$(( old + size )) ;; -) new=$(( old > size ? old - size : 0 )) ;;
      '<') new=$(( old < size ? old : size )) ;; '>') new=$(( old > size ? old : size )) ;;
      /) new=$(( old / size * size )) ;; %) new=$(( (old + size - 1) / size * size )) ;;
    esac
    now[$ino]=$new
  done
  for ino in "${order[@]}"; do
    f=${name[$ino]} new=${now[$ino]} old=${first[$ino]}
    [[ ${drop[$ino]} ]] && { (( dropped++ )) || drops=$f; }
    if [[ $old == new ]]; then make+=("$f")
    elif (( new > old )); then chg+=("$f") what='the length of'; _owl_mark
    elif (( new < old && new )); then keep+=("$f") cut=$(( cut + old - new ))
    elif (( new < old )); then chg+=("$f") what=empties; _owl_mark
    elif [[ ${drop[$ino]} ]]; then chg+=("$f") what='permissions on'; _owl_mark; fi
  done
  (( ${#keep[@]} )) && { _owl_human $cut; chg+=("${keep[@]}") what="cuts $human off the end of"; _owl_mark; }
  (( dropped )) && _owl_dropped
}
