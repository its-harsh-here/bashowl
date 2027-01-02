# mkdir: makes folders
# kind: 1
# options: -p, -v, -Z, -m 700, --parents, --verbose, --mode=700, --context
# declined: --context=some
# folder: echo 'GET / 200' > a.log; mkdir old closed; ln -s nowhere lost; ln -s old link; chmod 0 closed
# examples:
#   $ mkdir new
#   creates 1 folder: new
#   $ mkdir new/sub
#   there is no folder new
#   $ mkdir -p new/sub/deep
#   creates 3 folders: new  new/sub  new/sub/deep
#   $ mkdir new new/sub
#   creates 2 folders: new  new/sub
#   $ mkdir -p old/new new old
#   creates 2 folders: old/new  new
#   $ mkdir old new
#   creates 1 folder: new
#   old exists already
#   $ mkdir -p a.log/x
#   a.log is not a folder
#   $ mkdir a.log
#   a.log exists already
#   $ mkdir lost
#   lost exists already
#   $ mkdir -p link/x
#   creates 1 folder: link/x
#   $ mkdir "my folder" -- -odd
#   creates 2 folders: my folder  -odd
#   $ mkdir {2026,2027}
#   creates 2 folders: 2026  2027
#   $ mkdir -m 888 new
#   888 is not a mode, so mkdir will refuse
#   $ mkdir -m 0 new new/sub
#   creates 1 folder: new
#   you may not change what is in new by then
#   $ mkdir -p new/../other
#   no preview: new/../other leads back out of a folder that is not there yet
#   $ mkdir closed/x
#   no preview: you may not look inside closed
#   $ mkdir -p /etc/new
#   no preview: you may not change what is in /etc

_owl_mkdir() {
  _owl_load chmod || return
  local mask a t c w x f i=-1 n new made=0 bits parents opts path=() rest mc=(); local -A val=() done=(); local real=()
  _owl_all "$@" && _owl_options pvZm: 'parents/p verbose/v mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  (( ${#args[@]} )) || { last=fail; return; }
  [[ $opts == *m* ]] || _owl_umask_for
  if [[ $opts == *m* ]]; then
    _owl_mode "${val[m]}" || { _owl_fails "${val[m]:-an empty word} is not a mode, so mkdir will refuse"; return; }
    _owl_umask_for || return; _owl_adjust 511 1 $mask; bits=$new
  fi
  bits=${bits:-$(( 0777 & ~mask ))} parents=$(( 0777 & ~mask | 0300 ))
  _owl_enough; _owl_real "${args[@]}" || return
  for a in "${args[@]}"; do
    (( i++ )); [[ $a ]] || { _owl_fails "a folder needs a name"; continue; }
    t=${a%"${a##*[!/]}"}; t=${t:-/} n=0
    if [[ -e $t || -L $t ]]; then
      if [[ $opts != *p* ]]; then _owl_fails "$t exists already"; elif [[ ! -d $t ]]; then _owl_fails "$t is not a folder"; fi
      continue
    fi
    IFS=/ read -r -d '' -a path <<<"$t/"                                   # step by step, as mkdir -p goes
    unset "path[-1]"
    f=; [[ $t == /* ]] && f=/
    for (( x = 0; x < ${#path[@]}; x++ )); do
      c=${path[x]}; [[ $c ]] || continue
      [[ -d $f$c/ ]] && { f+=$c/; continue; }
      if [[ $c == . ]] && (( me )); then                       # new/. needs to go into a folder that this command made with -m
        w=${real[i]}; for rest in "${path[@]:x+1}"; do [[ $rest && $rest != @(.|..) ]] && w=${w%/*}; done
        t=${done[$w]}; [[ $t ]] && (( ! (t & 0100) )) && { _owl_fails "you may not look inside ${f%/} by then"; break; }
      fi
      [[ $c == . ]] && { (( x == ${#path[@]} - 1 )) && [[ $opts != *p* ]] && _owl_fails "$a exists already"; continue; }
      [[ -e $f$c || -L $f$c ]] && { _owl_fails "$f$c is not a folder"; break; }
      _owl_hidden "$f$c" && return
      w=${real[i]}; for rest in "${path[@]:x+1}"; do                       # the full path of this step
        [[ $rest == .. ]] && { why="$a leads back out of a folder that is not there yet"; return; }; [[ $rest && $rest != . ]] && w=${w%/*}
      done
      if [[ ! ${done[$w]} ]]; then
        (( x < ${#path[@]} - 1 )) && [[ $opts != *p* ]] && { _owl_fails "there is no folder $f$c"; break; }
        t=${w%/*}; t=${done[$t]}; if [[ $t ]] && (( me && (t & 0300) != 0300 )); then _owl_fails "you may not change what is in ${f%/} by then"; break; fi
        [[ $c == *[*?]* ]] && note+=("nothing matches $c, so that becomes the name")
        make+=("$f$c") kind[$f$c]=d n=1
        if (( x < ${#path[@]} - 1 )); then done[$w]=$parents; else done[$w]=$((bits | 01000000)); fi
      elif (( x == ${#path[@]} - 1 )) && [[ $opts != *p* ]]; then _owl_fails "$a exists already"
      fi
      f+=$c/
    done
  done
}
