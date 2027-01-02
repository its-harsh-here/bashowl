# engine.bash - works out what a command line would do, without running it.
#
# This runs in a throwaway copy of your shell. The plugin has already split the line into OWL_TOK, and
# "bashowl expand WORD" fills the array reply with what bash would turn that word into.
# The rule that matters most: when unsure, say "no preview". A wrong preview is worse than none.

# The plugin also says where this file is, in OWL_HOME, and which commands have a rule, in OWL_COMMANDS: /cp/mv/rm/
# "bashowl kind NAME" ends with the kind of a command, as in commands.txt, or with 0. OWL_OPEN is set while the last word may still grow.
[[ $BASHOWL_LIMIT =~ ^[1-9][0-9]{0,8}$ ]] || BASHOWL_LIMIT=5000      # stop counting after this many files

# ---- 1. Reading words -----------------------------------------------------------------------------

# Expands one word into reply. Sets why and fails when that is not possible. With a second word, the number of names before this one,
# a list that gets too long is cut, and names is set.
_owl_expand() {
  reply=(); bashowl expand "$@"
  case $? in
    0) if [[ $inner && $1 == *[*?[]* ]] && (( base_me != EUID )); then _owl_unseen "$1" || return; fi; return 0 ;;
    2) why=quiet ;;                                    # a quote is still open: wait for more
    3) why="${1:0:30} is not set, so bash will stop (set -u is on)" ;;
    *) why="${1:0:30} is only known once it runs" ;;
  esac
  return 1
}

# Fills args and flags from the words of a command.
_owl_words() {
  local w r only=; args=() flags=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for r in "${reply[@]}"; do
      if [[ $only ]]; then args+=("$r")
      elif [[ $r == -- ]]; then only=1
      elif [[ $r == -?* ]]; then flags+=("$r")
      else args+=("$r"); fi
    done
  done
}

# _owl_has x long : was the option -x, or --long, given?
_owl_has() {
  local f
  for f in "${flags[@]}"; do
    if [[ $f == --* ]]; then [[ -n $2 && ( $f == --$2 || $f == --$2=* ) ]] && return 0
    elif [[ -n $1 && $f == -*$1* ]]; then return 0; fi
  done
  return 1
}

# _owl_only letters long-options unsupported : gives up when there is an option we do not model.
_owl_only() {
  local f t
  for f in "${flags[@]}"; do
    if [[ $f == --* ]]; then [[ "|$2|" == *"|${f%%=*}|"* ]] || { why="${f%%=*} is not covered yet"; return 1; }
    else
      t=${f#-}; [[ $1 ]] && t=${t//[$1]/}; [[ -z $t ]] && continue
      if [[ $3 && $t == *[$3]* ]]; then why="$f is not covered yet"; else _owl_fails "$cmd stops with an error: it reads $f as an option"; fi
      return 1
    fi
  done
}

# _owl_options SHORT LONG words... : reads options the way getopt does, for commands where an option takes a word with it. The words are
# already expanded. SHORT is as in getopt, "cm:v", and with a + in front, options end at the first name. LONG names the letter each long option stands for, "mode/m: verbose/v context/Z::".
# opts gets the letters in the order they were given, val[x] the word that came with x, and args the rest.
_owl_options() {
  local s=$1 l=$2 w f k h only= need=; shift 2; args=() opts= val=()
  for w in "$@"; do
    if [[ $need ]]; then val[$need]=$w need=
    elif [[ $only || $w != -?* ]]; then args+=("$w"); [[ $s == +* ]] && only=1
    elif [[ $w == -- ]]; then only=1
    elif [[ $w == --* ]]; then
      f=${w%%=*} k= h=; for h in $l help/- version/-; do                 # a long option may be cut short, as long as only one fits
        [[ --$h == "$f"/* ]] && { k=${h##*/}; break; }
        [[ --$h == "$f"* ]] && { [[ $k && $k != "${h##*/}" ]] && { k='!'; break; }; k=${h##*/}; }
      done
      case $k in
        '' | '!') _owl_fails "$cmd stops with an error: it reads $w as an option"; return 1 ;;
        -) last=ok; return 1 ;;                                          # --help and --version only print
        ?::) val[${k:0:1}]= ; [[ $w == *=* ]] && val[${k:0:1}]=${w#*=} ;;
        ?:) if [[ $w == *=* ]]; then val[${k:0:1}]=${w#*=}; else need=${k:0:1}; fi ;;
        *) [[ $w == *=* ]] && { _owl_fails "$cmd stops with an error: ${w%%=*} takes no value"; return 1; } ;;
      esac
      opts+=${k:0:1}
    else
      for (( f = 1; f < ${#w}; f++ )); do
        k=${w:f:1}
        if [[ $s != *"$k"* || $k == : ]]; then _owl_fails "$cmd stops with an error: it reads $w as an option"; return 1; fi
        opts+=$k; [[ $s == *"$k:"* ]] || continue
        if [[ ${w:f+1} ]]; then val[$k]=${w:f+1}; else need=$k; fi; break
      done
    fi
  done
  [[ $need && $s == +* ]] && { hungry=1; return 1; }
  [[ ! $need ]] || { _owl_fails "$cmd stops with an error: -$need needs a word after it"; return 1; }
}
_owl_twice() { # letter : for an option whose every word is checked, while only the last one counts
  [[ ${opts//[!$1]/} == ??* ]] && why="the same option twice is not covered yet"
}
# Expands all words into reply. Of a wildcard that fits more names than we count it keeps only the first, unless one could be an option.
_owl_all() {
  local w all=() IFS=/
  for w in "$@"; do
    _owl_expand "$w" || return
    if (( ${#reply[@]} > BASHOWL_LIMIT )) && [[ "/${reply[*]}" != */-* ]]; then reply=("${reply[@]:0:BASHOWL_LIMIT+1}"); fi
    all+=("${reply[@]}")
  done
  reply=("${all[@]}")
}

_owl_enough() { # looks at no more names than we count
  (( ${#args[@]} > BASHOWL_LIMIT )) && { args=("${args[@]:0:BASHOWL_LIMIT}"); more=1 last=maybe; }
}
# Reads options the way getopt_long does, for commands that take values. Each word of the first argument is LETTERS/LONG:
# "f/force S:/suffix: u/update:: i/ /debug i::/in-place::". One : means that a value must follow, two that it can, after = or right behind the letter.
# flags gets the long name, as in --suffix=.bak, or the letter where there is no long one. args gets everything else.
_owl_getopt() {
  local spec=$1 o w l v r=() i hit only= exact; shift; args=() flags=()
  for w in "$@"; do
    _owl_expand "$w" ${#r[@]} || return
    # more than 1500 names, one by one, would take longer than a person waits, so bashowl expand has cut the list and set names.
    # rm takes its names in order, so the first 500 are right whatever follows. Of the rest, only options and the folders that matter most count
    [[ $names && $cmd != rm ]] && { why="more than 1500 names are too many to check one by one"; return 1; }
    r+=("${reply[@]}")
  done
  for (( i = 0; i < ${#r[@]}; i++ )); do
    w=${r[i]}
    if [[ $only || $w != -?* ]]; then args+=("$w"); continue; elif [[ $w == -- ]]; then only=1; continue; fi
    if [[ $w == --* ]]; then
      w=${w#--} v=; [[ $w == *=* ]] && v="=${w#*=}"; w=${w%%=*} hit=() exact=
      [[ $w ]] && for o in $spec help version; do
        o=${o#*/}; l=${o%%:*}; [[ $o && $l == "$w" ]] && hit=("$o") && break; [[ $o && $l == "$w"* ]] && hit+=("$o")
      done
      if (( ${#hit[@]} > 1 )); then why="--$w could be short for several options"; return 1; fi
      o=${hit[0]}; l=${o%%:*}
      if [[ ! $o || ( $v && $o != *: ) ]]; then _owl_fails "$cmd stops with an error: it does not know --$w${v:+ with a value}"; return 1; fi
      [[ $l == @(help|version) ]] && { args=() flags=(); return 1; }       # it prints that and stops
      if [[ $o == *[!:]: && ! $v ]]; then (( ++i < ${#r[@]} )) || { _owl_fails "--$l needs a word after it"; return 1; }; v="=${r[i]}"; fi
      flags+=("--$l$v")
    else
      w=${w#-}; while [[ $w ]]; do
        v=${w:0:1} w=${w:1} l=; for o in $spec; do [[ ${o%%/*} == *"$v"* && $v != [:/] ]] && { l=$o; break; }; done
        [[ $l ]] || { _owl_fails "$cmd stops with an error: it does not know -$v"; return 1; }
        o=-$v; [[ ${l#*/} ]] && { o=${l#*/}; o=--${o%%:*}; }
        if [[ ${l%%/*} == *:: ]]; then o+="=$w" w=
        elif [[ ${l%%/*} == *: ]]; then
          [[ $w ]] || { (( ++i < ${#r[@]} )) || { _owl_fails "-$v needs a word after it"; return 1; }; w=${r[i]}; }
          o+="=$w" w=
        fi
        flags+=("$o")
      done
    fi
  done
}
_owl_pick() { # option value choices... : which choice does the value mean? It may be shortened. Choices that mean the same are written a|b
  local o=$1 v=$2 c w hit=(); shift 2; reply=()
  for c in "$@"; do
    for w in ${c//|/ }; do [[ $w == "$v" ]] && { reply=("${c%%|*}"); return; }; done
    for w in ${c//|/ }; do [[ $w == "$v"* ]] && { hit+=("${c%%|*}"); break; }; done
  done
  (( ${#hit[@]} == 1 )) && { reply=("${hit[0]}"); return; }
  _owl_fails "$cmd stops with an error: $o cannot be '$v'"; return 1
}
_owl_offers() { # option words : does the command installed here know this option? Its help text has the words then
  [[ $help ]] || help=$(LC_ALL=C command "$cmd" --help 2>/dev/null)
  [[ $help == *"GNU coreutils"* ]] || { why="bashowl does not know this version of $cmd"; return 1; }
  [[ $help == *"$2"* ]] || { _owl_fails "$cmd here is too old for $1"; return 1; }
}
_owl_environment() { # name : what the command finds under this name in its environment, into reply
  reply=()
  [[ $given == *" $1 "* ]] && { why="$1 is set just for this command"; return 1; }
  [[ -v $1 && ${!1@a} == *x* ]] || return 0
  [[ $scrub ]] && { why="$scrub may not pass $1 on"; return 1; }
  reply=("${!1}")
}

_owl_fails() { note+=("$1"); last=fail; }                              # the command would end with an error
_owl_blind() { # sentence : this part of the line has no preview, but the others may have one
  local b; for b in "${blind[@]}"; do [[ $b == "$1" ]] && return; done; blind+=("$1")
}
_owl_hidden() { # a name that seems not to be there: or may you only not look? Then nobody knows
  local d=$1; while [[ ! -e $d && $d == */* ]]; do d=${d%/*}; [[ -d ${d:-/} ]] && ! { [[ -x ${d:-/} ]] && _owl_may x "${d:-/}"; } && { why="you may not look inside ${d:-/}"; return; }; done
  return 1
}
_owl_missing() { # a name that is not there: is it a pattern that matched nothing?
  _owl_hidden "$1" && return
  if [[ ! $1 ]]; then _owl_fails "an empty name does not exist"; elif [[ $1 == *[*?[]* ]]; then _owl_fails "nothing matches $1"; else _owl_fails "$1 does not exist"; fi
}
_owl_opens() { # names... : files that a command opens for writing before it does anything else. Fails at the first one it cannot open
  local f d w l=() keys=() bad=
  for f in "$@"; do
    [[ $f == /dev/std@(out|err) ]] && continue; w=$f
    if [[ -L $f ]]; then [[ -e $f ]] || { why="$f is a broken link"; return 1; }; f=$(realpath -- "$f"); f=${f#"$PWD"/}; fi
    d=.; [[ $f == */* ]] && d=${f%/*} && d=${d:-/}
    if [[ ! $f ]]; then bad="a file to write to has no name"
    elif [[ ! -d $d ]]; then _owl_hidden "$d" && return 1; bad="there is no folder $d"
    elif [[ -d $f ]]; then bad="$f is a folder"
    elif [[ -c $f || -b $f || -p $f ]]; then continue
    elif [[ ! -x $d ]] && _owl_may x "$d"; then why="you may not look inside $d"; return 1
    elif ! if [[ -e $f ]]; then _owl_may w "$w"; else _owl_may wx "$d"; fi; then bad="you may not write to $f"; fi
    [[ $bad ]] && break; l+=("$f")
  done
  _owl_once "${l[@]}" || return
  for f in "${reply[@]}"; do if [[ -e $f ]]; then over+=("$f"); else make+=("$f"); fi; done
  [[ ! $bad ]] || { _owl_fails "$bad, so $cmd stops"; return 1; }
}
_owl_listed() { [[ -r $1 ]] || { why="you may not look inside $1"; return 1; }; }     # folder : can you see which names are in it? What sudo sees doesn't help
_owl_empty() { # folder
  _owl_listed "$1" || return
  [[ -z $(find "${1/#-/./-}" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]
}

# Lists everything under the given paths into found, stopping at the limit. With flat set, only the paths themselves.
# walk=-L goes through links, and stay_on=-xdev doesn't go into other disks.
_owl_under() {
  local a=() t s p; found=()
  for p in "$@"; do [[ $p == -* ]] && p=./$p; a+=("$p"); done
  (( ${#a[@]} )) || return 0
  while IFS=$'\t' read -r -d '' t s p; do
    [[ $p ]] || { more=1; continue; }                                 # find could not read everything
    (( ${#found[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    found+=("$p"); kind[$p]=$t; size[$p]=$s
  done < <(find $walk "${a[@]}" $stay_on ${flat:+-maxdepth 0} -printf '%y\t%s\t%p\0' 2>/dev/null || printf 'x\t0\t\0')
}

# The same names without repeats, into reply. a.log, ./a.log, src/../a.log and link-to-this-folder/a.log are one file.
# keys gets the full path of every name given, in the same order.
_owl_once() {
  local p q i=0 r=() d=(); local -A real=() seen=(); keys=(); reply=()
  for p in "$@"; do _owl_split "$p"; real[$q]=1; done
  d=("${!real[@]}"); (( ${#d[@]} )) && readarray -d '' -t r < <(realpath -mz -- "${d[@]}" 2>/dev/null)
  (( ${#r[@]} == ${#d[@]} )) || { why="these names could not be looked up"; return 1; }
  for p in "${d[@]}"; do real[$p]=${r[i++]%/}; done
  for p in "$@"; do _owl_split "$p"; q=${real[$q]}${p:+/$p}; keys+=("$q"); [[ ${seen[/$q]} ]] || reply+=("$1"); seen[/$q]=1; shift; done
}
# The full path behind every name, with all links followed, into real.
_owl_real() {
  local p; real=(); (( $# )) || return 0
  readarray -d '' -t real < <(realpath -mz -- "$@" 2>/dev/null)
  if (( ${#real[@]} != $# )); then                                         # realpath refuses an empty name
    real=(); for p in "$@"; do real+=("${p:-/}"); done; readarray -d '' -t real < <(realpath -mz -- "${real[@]}" 2>/dev/null)
  fi
  (( ${#real[@]} == $# )) || { why="these names could not be looked up"; return 1; }
}
_owl_plain() { # name key : is the name written without going through a link or ..? here is the current folder
  local l=$1 s=$here; while [[ $l == ../* ]]; do l=${l#../} s=${s%/*}; done; l=${l#./}; l=${l%"${l##*[!/]}"}; [[ $l == /* ]] || l=$s/$l
  [[ $l == "$2" ]]
}
_owl_split() { # path : its folder into q, its last part into p
  p=${1%"${1##*[!/]}"}; case ${p##*/} in '' | . | ..) q=$1 p=; return ;; esac
  if [[ $p == */* ]]; then q=${p%/*}/ p=${p##*/}; else q=./; fi
}

# ---- Who runs it ----
# me is the user id a command runs as: yours, 0 behind sudo, or another one behind sudo -u NAME. Then as has the groups of that user, and login
# the name. root is set behind sudo and the like when they make the command root's.

_owl_may() { # rights path : may whoever runs this command do that? Rights are r, w and x. Ask this, and not [[ -w $file ]], which is only about you
  if [[ $as ]]; then
    bashowl may "$1" "$me" "$as" "$2"; case $? in 0) return 0 ;; 1) theirs_not=1 ;; *) why="bashowl can't see what $login may do with $2" ;; esac; return 1
  fi
  (( me || EUID == 0 )) || return 0
  [[ ( $1 != *r* || -r $2 ) && ( $1 != *w* || -w $2 ) && ( $1 != *x* || -x $2 ) ]]
}
_owl_read() { _owl_may r "$1" || return 1; [[ -r $1 ]] || return 2; }      # file : may they read it? 0 yes, 1 no, 2 yes, but you may not, so bashowl can't look
_owl_owns() { # path : does it belong to whoever runs this command?
  if [[ $as ]]; then bashowl may o "$me" "$as" "$1"; elif (( ! me )) && [[ $confined == ids ]]; then _owl_holds "$1" "$(stat -L -c %u -- "$1")"; else [[ -O $1 ]]; fi
}
_owl_groups() { groups=" ${as:-$(command id -G)} "; }                     # the groups of whoever runs this command, the main one first for others
_owl_umask() { # fills mask with the umask the command gets
  mask=$(( 8#$(umask) )); [[ $masked ]] || return 0
  case $masked in
    22) mask=$(( mask | 022 )) ;;                                        # sudo adds 022 to yours
    022) mask=$(( 022 )) ;;                                              # run0 starts from nothing
    *) [[ $masked == mine ]] && (( mask == 022 )) || { why="bashowl can't know the umask $cmd gets there"; return 1; } ;;     # some systems keep yours, others set 022
  esac
}

_owl_umask_for() { # the same, after _owl_mode. Only a mode such as +x, without u, g, o or a, depends on it
  local i; mask=$(( 8#$(umask) )); for (( i = 1; i < ${#mc[@]}; i += 5 )); do (( mc[i] )) || { _owl_umask; return; }; done
}

# ---- 2. What each command would do ------------------------------------------------------------------
# That is in rules/NAME.bash, one file for each command, and it is read only when that command is in the line.
# Its function _owl_NAME fills: del, over, make, chg, moved, back (paths) and warn, note (sentences). back has pairs, like moved: a file, and
# the name its old version is kept under. swap[path]=1 says that a new file takes the place of this one. grave has the warnings
# that stand above "no preview" too, and top the system folders for one of them: an ordinary user would miss them there.

_owl_knows() { [[ $OWL_COMMANDS == *"/$1/"* ]]; }                      # a / can't be part of a name, so nothing else matches
_owl_load() { # name : reads its rule, once. What is not a letter, digit or _ becomes _ in the function's name
  local f=_owl_${1//[!a-zA-Z0-9_]/_}
  declare -F "$f" >/dev/null || { builtin . "$OWL_HOME/rules/$1.bash" && declare -F "$f" >/dev/null; } || { why="bashowl's rule for $1 is missing or damaged"; return 1; }
}

# An ordinary user may not change everything. When a command would hit such a file, say so: how far it gets is hard to tell.
# n says how long each list was before this command, so that it only looks at what this one added. A rule can add its own check,
# and says in needs what it takes to change a file: folder (a new file takes its place), or nothing for writing into the file itself.
# With "checked" the rule has looked at all of chg by itself. With "either" it writes into the file, or replaces it where it may not.
_owl_allowed() {
  local p d in=("${del[@]:n[0]}" "${make[@]:n[2]}" "${moved[@]:n[4]}" "${back[@]:n[7]}") self=(); local -A seen=()
  case $needs in
    folder) in+=("${over[@]:n[1]}" "${chg[@]:n[3]}") ;;
    checked) self=("${over[@]:n[1]}") ;;
    owner) for p in "${chg[@]:n[3]}"; do _owl_owns "$p" || { why="$p belongs to someone else"; return; }; done ;;
    *) self=("${over[@]:n[1]}" "${chg[@]:n[3]}") ;;
  esac
  if [[ $as ]]; then                                                       # a name you can see may be out of reach for them
    for p in "${args[@]}"; do
      [[ $p == */* || -e $p || -L $p ]] || continue; p=${p%"${p##*[!/]}"}; d=.; [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
      [[ ${seen[$d]} ]] || { seen[$d]=1; [[ -d $d ]] && ! _owl_may x "$d" && { why="$login may not look inside $d"; [[ $d == . ]] && why="$login may not look inside this folder"; return; }; }
    done; seen=()
  fi
  for p in "${self[@]}"; do
    [[ ${swap[$p]} ]] && { in+=("$p"); continue; }
    _owl_may w "$p" && continue
    if [[ $needs == either ]]; then in+=("$p"); else why="you may not change $p"; return; fi
  done
  for p in "${in[@]}"; do
    p=${p%"${p##*[!/]}"}; d=.; [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
    if [[ ! ${seen[$d]} ]]; then
      seen[$d]=1; [[ -d $d ]] && ! _owl_may wx "$d" && { _owl_kernels "$d" && continue
        [[ $d == . ]] && d="this folder"; why="you may not change what is in $d"; return; }
    fi
    [[ -k $d && ( -e $p || -L $p ) ]] && ! _owl_owns_name "$p" && ! _owl_owns "$d" && { why="$p belongs to someone else"; return; }
  done
}

_owl_kernels() { # folder : root can't delete what the kernel puts there, in a container or not, and the row about attached disks says so
  (( ! me )) && [[ $cmd == rm ]] && [[ $1/ == /@(proc|sys)/* || $1 != /* && $(realpath -m -- "$1")/ == /@(proc|sys)/* ]]
}
_owl_owns_name() { if [[ -L $1 ]]; then [[ $(stat -c %u -- "$1") == "$me" ]]; else _owl_owns "$1"; fi; }    # for a link, the link itself

# A disk, folder or file can be attached at a name from somewhere else, as /etc/hosts is in a container. Such a name can't be deleted, renamed
# or replaced, not even by root. Writing into the file works. rm, rmdir, find, sed and shred look at this themselves.
_owl_attached() {
  local p d m mounts=() l=("${del[@]:n[0]}" "${moved[@]:n[4]}" "${back[@]:n[7]}"); local -A names=()
  for p in "${over[@]:n[1]}" "${chg[@]:n[3]}"; do [[ ${swap[$p]} || ( $needs == folder && $cmd != tar ) ]] && l+=("$p"); done
  (( ${#l[@]} )) && [[ $cmd != @(rm|rmdir|find|sed|shred) ]] || return 0
  _owl_load rm && _owl_mounts; for p in "${mounts[@]}"; do names[${p##*/}]=1; done
  for p in "${l[@]}"; do
    d=${p%"${p##*[!/]}"}; d=${d##*/}; [[ $d && ${names[$d]} ]] && _owl_mounted "$p" && { why="${p#./} is attached from somewhere else, so $cmd cannot delete, move or replace it"; return; }
  done
  for (( i = n[4]; i < ${#moved[@]}; i += 2 )); do                         # a folder with a disk in it can move, but only on its own disk
    p=${moved[i]}; [[ -d $p && ! -L $p ]] || continue
    m=$(realpath -- "$p"); [[ " ${mounts[*]}" == *" $m/"* ]] || continue
    d=.; [[ ${moved[i+1]} == */* ]] && d=${moved[i+1]%/*}/
    [[ $(stat -c '%d %m' -- "$p") == $(stat -c '%d %m' -- "$d") ]] || { why="something is attached inside $p, and $d is on another disk"; return; }
  done
}

# ---- 3. Commands without a rule -------------------------------------------------------------------------
# Silence means "this changes nothing". So each of these gets one line, unless it only reads.

_owl_plainly() { # words... : what they stand for, into plain. A word that nobody can know in advance stays as it is, and sets unsure
  local w; plain=() unsure=
  for w in "$@"; do
    if _owl_expand "$w"; then plain+=("${reply[@]}"); elif [[ $why == quiet ]]; then return 1; else why= unsure=1 plain+=("$w"); fi
  done
}
# May each word of plain stand in a command that only reads? one: a pattern for words that are fine alone. two: for options that always
# take the next word with them. most: how many names there may be. Any other word may mean a change.
_owl_fits() {
  local i w names=0
  for (( i = 0; i < ${#plain[@]}; i++ )); do
    w=${plain[i]}
    if [[ $two && $w == @($two) ]]; then (( ++i )); elif [[ $w == @($one) ]]; then [[ $w == -* ]] || (( ++names )); else return 1; fi
  done
  (( names <= ${most:-names} ))
}

# Commands that can change something, used in a way that doesn't. Each line allows only what is sure to read, so one that is missing here
# shows a line too many, and never one too few. A command with a rule needs no line here; git's rule asks for its own.
_owl_reads() {
  local one='!(-*)' two= most= all="${plain[*]}"
  [[ $unsure ]] && return 1
  [[ $all == --@(version|help) && $cmd == @(bash|perl|python|python3*|pip|npm|make|cargo|docker|podman|curl|wget|psql|sqlite3|mysql|mariadb|rsync|zstd|xz|gzip|nano|apt|apt-get|dpkg|systemctl|patch|parted|awk|mawk|git) ]] && return
  [[ $cmd:$all == @(python*:-V|perl:-v|npm:-v|curl:-V|ssh:-V) ]] && return
  case $cmd in
    sort) one='!(-*)|-*([bcCdfghiMnrRsuVz])?([kt]?*)|--@(reverse|unique|numeric-sort|general-numeric-sort|human-numeric-sort|version-sort|month-sort|random-sort|ignore-case|ignore-leading-blanks|dictionary-order|stable|zero-terminated|check|key=*|field-separator=*)'
      two='-*([bcCdfghiMnrRsuVz])[kt]|--key|--field-separator'; _owl_fits ;;
    uniq) one='!(-*)|-+([cdDiuz])|-[fsw]?*|--@(count|repeated|unique|ignore-case|zero-terminated|skip-fields=*|skip-chars=*|check-chars=*)' two='-[fsw]' most=1; _owl_fits ;;
    shuf) one='!(-*)|-+([erz])|-[ni]?*|--@(echo|repeat|zero-terminated|head-count=*|input-range=*)' two='-[ni]'; _owl_fits ;;
    awk | mawk | nawk) # the program may write with > or |, and run commands with system(). @ calls a function by a name made up on the way
      one='!(-*|*[>|@]*|*system*)|-F?*' two='-[Fv]'; _owl_fits ;;
    sdiff | wipefs) _owl_fits ;;                                       # without options, wipefs lists what it finds
    date) one='+*|-[uR]|-I*|-[dr]?*|--@(utc|universal|rfc-email|iso-8601*|rfc-3339=*|date=*|reference=*)' two='-?(u)[dr]|--date|--reference'; _owl_fits ;;
    hostname) one='-[aAdfiIsy]'; _owl_fits ;;
    domainname | nisdomainname | ypdomainname | zramctl) [[ ! $all ]] ;;
    localectl | timedatectl | hostnamectl) [[ $all == ?(status|show|list-*) ]] ;;
    loginctl) [[ $all == ?(@(list-|show-|session-status|user-status|seat-status)*) ]] ;;
    networkctl) [[ $all =~ ^((list|status|lldp)(\ .*)?)?$ ]] ;;
    stty) [[ $all == ?(-a|-g|size|speed) ]] ;;
    history) [[ $all == *([0-9]) ]] ;;
    mount) [[ $all == ?(-l) ]] ;;
    swapon) [[ $all == ?(-s|--show*|--summary) ]] ;;
    losetup) [[ $all == ?(-a|-l|--all|--list) ]] ;;
    hwclock) [[ $all == ?(-r|--show) ]] ;;
    dmesg) one='-+([deHkLPrStTuwWx])|-[lf]?*|--@(ctime|human|follow|follow-new|kernel|userspace|decode|reltime|notime|nopager|raw|color|color=*|level=*|facility=*|since=*|until=*)' two='-[lf]|--@(level|facility|since|until)'; _owl_fits ;;
    ip) [[ $all =~ ^(-(4|6|s|d|br|brief|c|color|o|j|p)\ )*((a|addr|address|l|link|r|ro|route|n|neigh|neighbour|ru|rule|netns)(\ (show|list|ls|lst)(\ .*)?)?|(r|ro|route)\ get\ [^\ ]+)$ ]] ;;
    bridge | tc) [[ $all =~ ^[a-z]+\ (show|list|ls)(\ .*)?$ ]] ;;
    systemctl) [[ $all =~ ^((--(user|system|no-pager|all|full|failed|type=[a-z,]+|state=[a-z,]+)|-a|-l)(\ |$))*((status|show|cat|help|is-active|is-enabled|is-failed|is-system-running|list-[a-z-]+|get-default|show-environment)(\ .*)?)?$ ]] ;;
    service) [[ $all == --status-all || $all =~ ^[^\ -][^\ ]*\ status$ ]] ;;
    journalctl) # the number after -n is optional, so the next word may be an option
      one='!(-*)|-+([abefknqrx])|-[nbopu]?*|--@(since=*|until=*|unit=*|user-unit=*|lines=*|boot=*|output=*|priority=*|grep=*|no-pager|follow|dmesg|reverse|user|system|disk-usage|list-boots|utc|no-hostname|catalog|all|full)'
      two='-*([abefkqrx])[opuSUgt]|--@(since|until|unit|user-unit|output|priority|grep|identifier)'; _owl_fits ;;
    apt) one='!(-*)|-a|--@(installed|upgradable|upgradeable|all-versions|names-only|full)'; [[ ${plain[0]} == @(list|show|search|policy|depends|rdepends) ]] && _owl_fits ;;
    apt-mark) [[ $all =~ ^show(auto|manual|hold|held|install|remove|purge)(\ [^\ -][^\ ]*)*$ ]] ;;
    dpkg) [[ $all =~ ^(-[lLsSpCVIc]|--(list|listfiles|status|search|print-avail|audit|verify|info|contents|get-selections|print-architecture|print-foreign-architectures|compare-versions))(\ .*)?$ ]] ;;
    dpkg-deb) [[ $all =~ ^(-[cIfW]|--(contents|info|field|show))(\ .*)?$ ]] ;;
    update-alternatives) [[ $all =~ ^--(list|display|query|get-selections)(\ [^\ ]+)?$ ]] ;;
    crontab) [[ $all =~ ^(-u\ [^\ ]+\ )?-l$ ]] ;;
    sysctl) one='!(-*|*=*)|-+([aAbeNnX])|--@(all|names|values|ignore)'; (( ${#plain[@]} )) && _owl_fits ;;
    fdisk | parted) [[ $all =~ ^(-l|--list)(\ [^\ -][^\ ]*)*$ ]] ;;
    sfdisk) [[ $all =~ ^(-l|--list|-d|--dump)(\ [^\ -][^\ ]*)*$ ]] ;;
    tune2fs) [[ $all =~ ^-l\ [^\ -][^\ ]*$ ]] ;;
    fuser) one='!(-*)|-+([muvaI4])'; _owl_fits ;;
    chage) [[ $all =~ ^(-l|--list)\ [^\ ]+$ ]] ;;
    passwd) [[ $all =~ ^(-S|--status)(\ [^\ -][^\ ]*)?$ ]] ;;
    ssh-add) [[ $all == -[lL] ]] ;;
    nft) [[ $all =~ ^(-[anj]+\ )*list\ .*$ ]] ;;
    iptables | ip6tables) [[ $all =~ ^(-t\ [a-z]+\ )?(-[nvx]+\ )*-[nvx]*[LS][nvx]*(\ -[nvx]+|\ --line-numbers|\ [A-Za-z][A-Za-z_-]*)*$ ]] ;;
    ufw) [[ $all =~ ^status(\ (verbose|numbered))?$ ]] ;;
    kmod) [[ $all == list ]] ;;
    udevadm) one='!(-*)|-a|--attribute-walk|-[qnp]?*|--@(query|name|path)=*' two='-[qnp]'; [[ ${plain[0]} == @(info|monitor) ]] && _owl_fits ;;
    docker | podman) [[ $all =~ ^((ps|images|logs|inspect|version|info|stats|top|port|history|search|diff|events)(\ .*)?|(container|image|volume|network|system)\ (ls|list|inspect|ps|df|logs)(\ .*)?|compose\ (ps|ls|logs|config|images|top))$ ]] ;;
    pip) _owl_fits && [[ ${plain[0]} == @(list|show|freeze|check) ]] ;;
    npm) _owl_fits && [[ ${plain[0]} == @(ls|list|view|outdated) ]] ;;
    git) # --output writes a file, and grep -O opens a program
      while [[ $all =~ ^(--no-pager|-P|-C\ [^\ ]+)\ (.*)$ ]]; do all=${BASH_REMATCH[2]}; done
      [[ $all != *' --ou'* && ! $all =~ ^grep\ (.*\ )?(-[A-Za-z0-9]*O|--op) ]] &&
        [[ ! $all || $all =~ ^(status|log|diff|show|grep|blame|rev-parse|rev-list|ls-files|ls-tree|describe|shortlog|cat-file|whatchanged|help|version|merge-base|name-rev|for-each-ref|show-ref|check-ignore|count-objects|cherry|range-diff|branch\ --list|tag\ (-l|--list)|config\ (--(global|local|system)\ )?(--get|--get-all|--get-regexp|-l|--list)|stash\ (list|show)|worktree\ list|submodule\ status|remote\ get-url|reflog\ show)(\ .*)?$ ||
          $all =~ ^(tag|remote|reflog|submodule|remote\ -v|config\ [A-Za-z0-9.-]+|branch(\ (-a|-r|-v|-vv|-l|--all|--list|--remotes|--show-current|--merged|--no-merged|--verbose))*)$ && $all != 'config -'* ]] ;;
    *) return 1 ;;
  esac
}

# What a command of kind 5 would run. Nobody can know in advance what that does, unless the code is written out, and looking into that is
# still to come.
_owl_runs() {
  local i w c= takes= skip=0 shell= code= file= inner= odd=
  case $cmd in
    sh | bash | dash | rbash | python | python3* | perl)
      case $cmd in python*) takes=WX c=c ;; perl) takes=I c=eE ;; *) takes=oO c=c shell=1 ;; esac
      for (( i = 0; i < ${#plain[@]}; i++ )); do
        w=${plain[i]}
        if [[ $w == -- ]]; then file=${plain[i+1]}; break
        elif [[ $w == --@(rcfile|init-file) ]]; then (( ++i ))
        elif [[ $w == --* ]]; then odd=1; continue
        elif [[ $shell && $w == -*c* || $w == -*[$c] ]]; then
          [[ $w == -*([cx]) ]] || odd=1
          code=${plain[i+1]}; while [[ $shell && $code == -* ]]; do (( ++i )); odd=1; code=${plain[i+1]}; done; break
        elif [[ $w == -*[$c]?* ]]; then code=${w#*[$c]}; break
        elif [[ $cmd == python* && $w == -m* ]]; then file=${w#-m}; file="the module ${file:-${plain[i+1]}}"; break
        elif [[ $w == [-+]*[$takes] ]]; then odd=1; (( ++i ))
        elif [[ $w != -?* && ! ( $shell && $w == +?* ) ]]; then file=$w; break
        elif [[ $w != -x ]]; then odd=1; fi
      done
      [[ $shell && $code && ! $odd$unsure && $cmd != rbash ]] && { _owl_code "$cmd" "$code"; return; }
      [[ $file == - ]] && file=
      if [[ ! $code$file ]]; then
        if [[ $prev == @('|'|'|&') ]]; then _owl_blind "runs whatever ${source:-comes in} ${source:+prints}"
        elif [[ $stdin == /dev/null ]]; then _owl_blind "runs the text after <<"
        elif [[ $stdin ]]; then file=$stdin
        else _owl_blind "opens $cmd, and what you type in there decides what changes"; fi
      fi ;;
    eval) code="${plain[*]}" ;;
    . | source) file=${plain[0]} ;;
    editor | ex | nano | pico | rnano | rview | vi | view | vim | vim.tiny | sudoedit | visudo) _owl_blind "opens an editor, and what you do in there decides what changes" ;;
    make) _owl_blind "runs what the Makefile says, and bashowl can't look inside" ;;
    awk | mawk | nawk) _owl_blind "this awk program may write files or run commands, and there is no preview for it yet" ;;
    curl | wget | fc | telnet | inetutils-telnet | nc | netcat | nc.traditional | redis-cli) _owl_blind "no preview for $cmd yet" ;;
    exec | nice | timeout | stdbuf | setsid | watch | xargs | chroot | ssh)
      case $cmd in exec) takes=a ;; nice) takes=n ;; timeout) takes=ks skip=1 ;; stdbuf) takes=ioe ;; watch) takes=nq ;; xargs) takes=adEILnPs ;; chroot) skip=1 ;; ssh) takes=BbcDEeFIiJLlmOoPpQRSWw skip=1 ;; *) takes=' ' ;; esac
      for (( i = 0; i < ${#plain[@]}; i++ )); do
        w=${plain[i]}
        if [[ $w == -- ]]; then (( ++i )); break
        elif [[ $w == --*=* || $w == --@(null|no-run-if-empty|verbose|interactive|foreground|preserve-status|differences|color|no-title|beep|errexit|fork|wait|ctty) ]]; then continue
        elif [[ $w == --* ]]; then inner='another command'; break                         # this option may take the next word with it
        elif [[ $w != -?* ]]; then break
        elif [[ $w =~ ^-[^$takes]*[$takes]$ ]]; then (( ++i )); fi
      done
      file=${plain[i+skip-1]}; w=${plain[i+skip]}; [[ $inner ]] || inner="${plain[*]:i+skip}"
      if [[ $cmd == ssh ]]; then
        if [[ $inner ]]; then _owl_cut "$inner"; _owl_blind "runs on ${file:-another computer}: $short"; else _owl_blind "opens a shell on ${file:-another computer}, and what you type in there decides what changes"; fi; return
      fi
      [[ $inner ]] || return                                             # nice alone only prints, and exec alone opens files
      if [[ $cmd != @(exec|chroot) && $inner != *[';&|<>$`(']* && ! $unsure ]]; then bashowl kind "$w"; (( $? == 4 )) && [[ $w != @(less|file|ss|jobs) ]] && return; fi
      _owl_cut "$inner"; _owl_blind "runs $short, and bashowl doesn't look behind $cmd yet"; return ;;
    *) _owl_blind "no preview for $cmd yet, and it can run other code" ;;
  esac
  if [[ $code ]]; then _owl_cut "$code"; _owl_blind "runs this code: $short"
  elif [[ $file ]]; then _owl_cut "$file"; _owl_blind "runs $short, and bashowl can't look inside"; fi
}
_owl_cut() { short=$1; (( ${#short} > 60 )) && short="${short:0:57}..."; }

_owl_unruled() { # words... : after a command that has no rule
  local k w plain=() unsure= short
  bashowl kind "$cmd"; k=$?
  if (( k == 4 )); then                                                  # it reads, but not with each of these options
    [[ $cmd == @(less|file|ss|jobs) ]] || return 0; _owl_plainly "$@" || return
    for w in "${plain[@]}"; do case $cmd:$w in
      less:-[!-]*[oO]* | less:-[oO]* | less:--[lL][oO][gG]-* | file:-*C* | file:--co* | ss:-[!-]*[KD]* | ss:-[KD]* | ss:--k* | ss:--d* | jobs:-x) _owl_blind "no preview for $cmd $w yet"; return ;;
    esac; done; return 0
  fi
  # While the last word may still grow, a name that doesn't exist is just one that isn't finished. Entered like this it does nothing.
  (( ! k && ! $# && ! ${#redir[@]} )) && [[ $OWL_OPEN && $at_end ]] && ! type -t -- "$cmd" >/dev/null && return
  _owl_plainly "$@" || return
  if [[ $cmd == */* ]]; then _owl_cut "$cmd"; _owl_blind "runs $short, and bashowl can't look inside"
  elif _owl_reads; then return 0
  elif (( k == 5 )); then _owl_runs
  elif (( k )); then _owl_blind "no preview for $cmd yet"
  else _owl_cut "$cmd"; _owl_blind "bashowl doesn't know $short, so it can't say what this does"; fi
}

# ---- 4. Walking the line --------------------------------------------------------------------------------

_owl_mark() { local i; for (( i = ${#ways[@]}; i < ${#chg[@]}; i++ )); do ways[i]=$what; done; }   # each name in chg keeps its own what
_owl_count() { count=$(( ${#del[@]} + ${#over[@]} + ${#make[@]} + ${#chg[@]} + ${#moved[@]} + ${#back[@]} + ${#warn[@]} + ${#blind[@]} )); }

_owl_command() { # separator words... : one command from the line
  local lost=$base_lost me=$base_me as=$base_as root=$base_root scrub=$base_scrub masked=$base_masked login=$base_login home= goes= code= shell= rest=() ended= wrapped= theirs_not= from= lean= dashed= plainly= confined=
  local sep=$1 cmd= neg= dead= before count n words=() redir=() m opened=() how=() w i rule asks= stdin= needs= looks= ran= unnamed= outside= alien= given= help= names= tokens=("${@:2}") source=$who path= hup=; shift
  (( $# )) || return
  _owl_count; before=$count; n=(${#del[@]} ${#over[@]} ${#make[@]} ${#chg[@]} ${#moved[@]} ${#warn[@]} ${#note[@]} ${#back[@]} ${#blind[@]})
  [[ $prev == @('|'|'|&') ]] && stdin=/dev/null                           # where its input comes from, if not from the terminal
  while (( $# )); do
    case $1 in
      '>' | '>|' | '>>' | [0-9]'>' | [0-9]'>|' | [0-9]'>>' | '<' | [0-9]'<') [[ $1 == ?(0)'<' ]] && stdin=$2; redir+=("${1#[0-9]}" "$2"); shift ;;
      '&>') if [[ $2 == '>' ]]; then redir+=('>>' "$3"); shift; else redir+=('>' "$2"); fi; shift ;;
      '>&') [[ $2 == [0-9-]* ]] || redir+=('>' "$2"); shift ;;
      '<<<' | '<<' | '<<-') stdin=/dev/null; shift ;;
      [0-9]'<&'*) why="$1 is not covered yet"; return ;;
      '<>') why="<> is not covered yet"; return ;;
      [0-9]'>&'[0-9-]*) ;;
      '(' | ')') why="brackets are not covered yet"; return ;;
      *) words+=("$1") ;;
    esac
    shift
  done
  set -- "${words[@]}"
  while (( $# )); do
    w=${1#\\}; w=${w#/usr}; w=${w#/bin/}
    if [[ $w == @(sudo|doas|su|runuser|pkexec|run0) ]] && { [[ $outside || $w != "$1" ]] || ! { [[ $mine == *" $w "* ]] || declare -F -- "$w" >/dev/null; }; }; then
      outside=$w dashed= plainly=; _owl_load sudo && _owl_wrapper "$@" || return
      [[ $goes ]] && { _owl_go || return; }
      set -- "${rest[@]}"; [[ $ended ]] && break
    elif [[ $1 == env ]]; then
      [[ $2 == -* ]] && { why="$1 $2 is not covered yet"; return; }
      outside=$1 plainly=; shift
    elif [[ $outside && $1 == @(builtin|command|time|!) ]]; then
      type -P "$1" >/dev/null && { why="$outside $1 is not covered yet"; return; }
      ended=unknown; _owl_fails "$1 is built into bash, so $outside cannot run it"; ended=$last; set --; break
    elif [[ $1 == builtin ]]; then
      shift; [[ $1 == -- ]] && shift; (( $# )) || break
      _owl_expand "$1" || return; [[ $'\n'$(compgen -b)$'\n' == *$'\n'"${reply[0]}"$'\n'* ]] || { alien=${reply[0]}; set --; break; }
    elif [[ $1 == command && $2 == -[vV] ]]; then set -- type "${@:3}"; break                 # it only looks the name up
    elif [[ $1 == @(command|nohup|time) && $2 == -* ]]; then
      if [[ $1 == @(command|time) && $2 == @(-p|--) ]]; then set -- "$1" "${@:3}"; else why="$1 $2 is not covered yet"; return; fi
    elif [[ $1 == @(command|nohup|time|!) ]]; then [[ $1 == '!' ]] && neg=1; [[ $1 == nohup ]] && stdin=/dev/null outside=$1 hup=1; [[ $1 == command ]] && plainly=1; shift
    elif [[ $1 =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]]; then
      if [[ $plainly || $outside == @(doas|pkexec|run0|nohup) ]]; then     # only the shell, env and sudo read this as a variable
        ended=fail; _owl_fails "there is no command ${1:0:30}"; set --; break
      fi
      [[ $dashed && $outside == sudo ]] && { why="some versions of sudo look for a command named ${1:0:30} here"; return; }
      (( $# == 1 )) && [[ $sep != '|' ]] && frozen="an earlier part of this line sets a variable first"; given+=" ${1%%[+=]*} "; shift
    else break; fi
  done
  if [[ $1 == @(for|while|until|if|then|else|elif|fi|do|done|case|esac|select|function|'{'|'}'|'[['|coproc) ]]; then why="loops and conditions are not covered yet"; return; fi
  while (( $# )) && [[ ! $cmd ]]; do                                        # $x can be empty, or hold several words: x="rm -f"
    _owl_expand "$1" || return; shift; (( ${#reply[@]} )) || continue
    path=${reply[0]} cmd=${path##*/}; [[ $cmd ]] || break; reply=("${reply[@]:1}"); set -- "${reply[@]@Q}" "$@"
  done
  [[ $path == */* && ${path%/*} != ?(/usr|/usr/local)/?(s)bin ]] && cmd=$path                       # ./mv can be any program
  who=$cmd
  if [[ $frozen ]] && { [[ $code ]] || _owl_knows "$cmd" || (( ${#redir[@]} )); }; then why=$frozen; return; fi
  [[ "${words[*]}" =~ \$\{[^}]*=|\$(\(\(|\[).*(=|\+\+|--) || $cmd == printf && "$*" == *-v* ]] && frozen="an earlier part of this line sets a variable first"
  last=${ended:-unknown} args=(); [[ $alien ]] && _owl_fails "$alien is not built into bash, so builtin will refuse"
  if [[ $code ]]; then cmd=$outside; _owl_load bash && _owl_code "$shell" "$code"
  elif [[ $cmd && ! $outside ]] && { [[ $mine == *" $cmd "* ]] || declare -F -- "$cmd" >/dev/null; }; then
    _owl_knows "$cmd" && { why="$cmd is a function of your own here"; return; }
    frozen="an earlier part of this line runs a function first"
    _owl_blind "runs your own function $cmd, and bashowl can't look inside"
  else
    case $cmd in
      cd)
        _owl_words "$@" || return; reply=("${flags[@]}" "${args[@]}")
        (( ${#reply[@]} )) || reply=("$HOME")                              # also for cd $x, when x is empty
        if [[ ! $outside && $lost ]]; then
          _owl_lost "${reply[@]}" && return; base_lost=
        fi
        if [[ $outside ]]; then
          if type -P cd >/dev/null; then last=maybe; [[ ! $goes$as && -d ${reply[0]} ]] && last=ok; else _owl_fails "cd is built into bash, so $outside cannot run it"; fi
        elif [[ $sep == @('|'|'&'|'|&') ]]; then :
        elif [[ $as ]] && ! _owl_may x "${reply[0]}"; then _owl_fails "you may not open ${reply[0]}"
        elif [[ $inner ]] && { _owl_hidden "${reply[0]}/x" || [[ -d ${reply[0]} && ! -x ${reply[0]} ]] && (( base_me != EUID )); }; then why="you may not look inside ${reply[0]}"; return
        elif [[ $inner ]] && { local whole=1; _owl_anchor 0 0 0 0 0 0 0 0; whole= strayed=1; false; }; then :
        elif builtin cd -- "${reply[0]}" &>/dev/null; then last=ok went=1
        elif [[ -d ${reply[0]} ]]; then _owl_fails "you may not open ${reply[0]}"
        else _owl_fails "there is no folder ${reply[0]}"; fi ;;
      true | : | echo | printf) last=ok ;;
      false) last=fail ;;
      export | declare | typeset | local | readonly | read | mapfile | readarray | unset | eval | source | . | set | shopt | pushd | popd | let | trap | exec | alias | unalias | getopts | umask)
        if [[ $outside ]]; then
          if type -P "$cmd" >/dev/null; then _owl_unruled "$@"; else _owl_fails "$cmd is built into bash, so $outside cannot run it"; fi
        else
        frozen="an earlier part of this line changes the shell first"
        [[ $cmd == @(eval|source|.|exec) ]] && _owl_unruled "$@"; fi ;;
      *) if _owl_knows "$cmd"; then
           if [[ $lost && $cmd != @(bash|sh|dash) ]]; then _owl_all "$@" || return; set -- "${reply[@]@Q}"; _owl_lost "${reply[@]}" && return; fi
           _owl_load "$cmd" || return; rule=_owl_${cmd//[!a-zA-Z0-9_]/_} last=ok
           case $cmd in                                                    # may it change something, if not now, then with one file more?
             find) [[ "$*" =~ -(delete|exec|ok|fprint|fls) ]] && acts=1 ;;
             git) [[ "$*" =~ (^| )(status|log|diff|show|blame|grep|branch)( |$) ]] || acts=1 ;;
             *) acts=1 ;;
           esac
           $rule "$@"; elif [[ $cmd ]]; then _owl_unruled "$@"; fi ;;
    esac
  fi
  [[ $why || ! $rule ]] || _owl_attached
  [[ ! $why ]] && (( me )) && { _owl_allowed; [[ ! $why && $rule ]] && declare -F "${rule}_allowed" >/dev/null && "${rule}_allowed"; }
  [[ ! $why && $rule ]] && (( me == 0 || me == 65534 )) && _owl_load chmod && _owl_weak && _owl_strangers "$@"
  [[ ! $why ]] && (( me != EUID )) && _owl_unsure_names
  [[ $lost && ! $why ]] && for w in "${del[@]:n[0]}" "${over[@]:n[1]}" "${make[@]:n[2]}" "${chg[@]:n[3]}" "${moved[@]:n[4]}" "${back[@]:n[7]}"; do
    [[ $w == /* ]] || { why="$lost, and you may not look in there"; return; }
  done
  [[ $from ]] && { _owl_load bash && _owl_anchor "${n[@]}"; builtin cd -- "$from" || why="this folder cannot be opened again"; }
  if [[ $theirs_not ]]; then                                               # what the rules call "you" is whoever runs the command
    [[ $why == "you may not"* ]] && why="$login${why#you}"; for (( i = n[6]; i < ${#note[@]}; i++ )); do [[ ${note[i]} == "you may not"* ]] && note[i]="$login${note[i]#you}"; done
  fi
  [[ $why ]] && return
  _owl_inside
  if [[ $hup && $cmd && $sep != @('|'|'|&') ]]; then                       # on a terminal, nohup writes to a file
    for w in "${tokens[@]}"; do [[ $w == @(?(1)@('>'|'>|'|'>>')|'&>'|'>&') ]] && hup=; done
    [[ $hup ]] && note+=("what it prints goes to the end of nohup.out")
  fi
  [[ $neg ]] && case $last in ok) last=fail ;; fail) last=ok ;; esac
  _owl_mark; m=(${#del[@]} ${#over[@]} ${#make[@]} ${#chg[@]} ${#moved[@]} ${#warn[@]} ${#note[@]} ${#back[@]} ${#blind[@]})
  for (( i = 0; i < ${#redir[@]}; i += 2 )); do _owl_redirect "${redir[i]}" "${redir[i+1]}"; [[ $why || $dead ]] && return; done
  _owl_count; (( count > before )) && (( steps++ ))
}

_owl_inside() { # is there a command inside a word, as in $(...)?
  reply=(); bashowl runs "${tokens[@]}" && _owl_blind "${reply[0]:0:40} runs too, and bashowl doesn't look inside yet"
}
# looks=. from a rule says that the command reads what is in its files, so a > that empties one of them under another name changes what it does.
# In place of the dot can be one more file that it reads.
_owl_redirect() { # operator word
  local op=$1 w=$2 d p k lost keys=() me=$base_me as=$base_as                   # the shell opens it, before sudo even starts
  [[ $w ]] || return; _owl_expand "$w" || return
  (( ${#reply[@]} == 1 )) || { why="$w is not a single file name"; return; }
  w=${reply[0]}; lost=$base_lost; [[ $lost ]] && _owl_lost "$w" && return
  if [[ $op == '<' ]]; then
    if [[ ! -e $w ]]; then (( me != EUID )) && _owl_hidden "$w" && return  # unless an earlier > has just made it
      _owl_once "$w" "${opened[@]}" || return; for p in "${keys[@]:1}"; do [[ $p == "${keys[0]}" ]] && return; done; _owl_dead "$w does not exist"
    elif ! _owl_may r "$w"; then _owl_dead "${base_login:-you} may not read $w${wrapped:+, and $wrapped does not cover the < part}"; fi
    return
  fi
  if [[ -d $w ]]; then _owl_dead "$w is a folder"; return; fi
  [[ -c $w || -b $w || -p $w || $w == /dev/* ]] && return
  if [[ $w == */* && ! -d ${w%/*}/ ]]; then (( me != EUID )) && _owl_hidden "$w" && return; _owl_dead "there is no folder ${w%/*}"; return; fi
  if [[ -L $w ]]; then [[ -e $w ]] || { why="$w is a broken link"; return; }; w=$(realpath -- "$w"); w=${w#"$PWD"/}; fi
  d=.; [[ $w == */* ]] && d=${w%/*} && d=${d:-/}
  [[ -e $w ]] || (( base_me == EUID )) || { _owl_hidden "$w" && return; }
  if ! if [[ -e $w ]]; then _owl_may w "$w"; else _owl_may wx "$d"; fi; then
    [[ $why ]] || _owl_dead "${base_login:-you} may not write to $w${wrapped:+, and $wrapped does not cover the $op part}"; return
  fi
  _owl_knows "$cmd" || args=()
  [[ $ran ]] && { _owl_meets "$w" && return; args=(); }
  [[ $looks && -e $w ]] && for p in "$looks" "${args[@]}"; do              # a link, or a second name of the same file
    [[ $p -ef $w ]] && { why="$w is also among the files $cmd works on"; return; }
  done
  _owl_once "$w" "${opened[@]}" "${args[@]}" || return; k=${keys[0]}
  for p in "${args[@]}"; do                                                # a link to a folder, where the command goes through it
    [[ -L ${p%"${p##*[!/]}"} && -d $p && ( $p == */ || $cmd != @(rm|mv|ln|unlink|rmdir) ) && $k/ == "$(realpath -- "$p")"/* ]] && { why="$w is also among the files $cmd works on"; return; }
  done
  for (( d = 1; d < ${#keys[@]}; d++ )); do
    p=${keys[d]}
    if (( d > ${#opened[@]} )); then                                       # bash opens it before the command looks at its files
      [[ $k/ == "$p"/* ]] && { why="$w is also among the files $cmd works on"; return; }
    elif [[ $p == "$k" ]]; then                                            # opened twice in this command, as in > a 2> a
      [[ -o noclobber || $op != '>>' && ${how[d-1]} == '>>' ]] && why="$w is opened twice here"; return
    fi
  done
  [[ $unnamed ]] && (( m[0] + m[3] > n[0] + n[3] )) && { why="$cmd may change $w too"; return; }
  opened+=("$w") how+=("$op")
  if [[ ! -e $w ]]; then make+=("$w")
  elif [[ $op == '>>' ]]; then chg+=("$w"); what='the end of'; _owl_mark
  elif [[ -o noclobber && $op != *'|' ]]; then _owl_dead "noclobber is on and $w exists"
  else over+=("$w"); [[ " ${note[*]}" == *" > empties the file first"* ]] || note+=("> empties the file first"); fi
}
_owl_dead() { # reason : bash cannot open the file, so the whole command never starts
  del=("${del[@]:0:n[0]}" "${del[@]:m[0]}") over=("${over[@]:0:n[1]}" "${over[@]:m[1]}") make=("${make[@]:0:n[2]}" "${make[@]:m[2]}") chg=("${chg[@]:0:n[3]}" "${chg[@]:m[3]}") ways=("${ways[@]:0:n[3]}" "${ways[@]:m[3]}")
  back=("${back[@]:0:n[7]}" "${back[@]:m[7]}") moved=("${moved[@]:0:n[4]}" "${moved[@]:m[4]}") blind=("${blind[@]:0:n[8]}" "${blind[@]:m[8]}") warn=("${warn[@]:0:n[5]}" "${warn[@]:m[5]}") note=("${note[@]:0:n[6]}" "${note[@]:m[6]}")
  _owl_inside; _owl_fails "$1, so ${cmd:-this} will not run"; dead=1                           # bash runs $(...) before it opens the file
}

_owl_merge() { # a file that several parts of the line write is still one file, as in tee a < b | cat >> a
  local i n=${#over[@]} m=${#make[@]} x=() y=() z=() s=() keys=(); local -A seen=()
  (( n + m + ${#chg[@]} > 1 )) || return; _owl_once "${over[@]}" "${make[@]}" "${chg[@]}" || return
  for i in "${!over[@]}"; do [[ ${seen[/${keys[i]}]} ]] || x+=("${over[i]}"); seen[/${keys[i]}]=1; done
  for i in "${!make[@]}"; do [[ ${seen[/${keys[n+i]}]} ]] || y+=("${make[i]}"); seen[/${keys[n+i]}]=1; done
  for i in "${!chg[@]}"; do
    [[ ${seen[/${keys[n+m+i]}]} && ${ways[i]} == 'the '@(end|text)' of' || ${seen[${ways[i]}/${keys[n+m+i]}]} ]] && continue
    seen[${ways[i]}/${keys[n+m+i]}]=1 z+=("${chg[i]}") s+=("${ways[i]}")
  done
  over=("${x[@]}") make=("${y[@]}") chg=("${z[@]}") ways=("${s[@]}")
}
_owl_walk_line() { # words... : every command of a line
  local tok=("$@") n=$# i w seg=() prev= i0
  for (( i = 0; i <= n; i++ )); do
    w=${tok[i]-;}; [[ $w == '#'* ]] && { i=$n; w=';'; }            # a comment ends the line
    case $w in
      ';' | '&&' | '||' | '|' | '|&' | '&' | ';;' | $'\n')
        if [[ $prev == '&&' && $last == fail ]]; then (( ${#seg[@]} )) && note+=("so the part after && will not run")
        elif [[ $prev == '||' && $last == ok ]]; then :
        elif [[ $prev == @('&&'|'||') && $last == maybe ]]; then why="the part before $prev may end with an error"
        else
          (( i >= n )) && at_end=1
          _owl_count; i0=$count; _owl_command "$w" "${seg[@]}"; _owl_count
          [[ $prev == '||' && $last_before == unknown && $count -gt $i0 ]] && note+=("only if the part before || fails")
        fi
        [[ $prev$w == '|&' ]] && (( ! ${#seg[@]} )) && w='|'                 # |& arrives in two pieces
        last_before=$last prev=$w seg=(); [[ $why ]] && break ;;
      *) seg+=("$w") ;;
    esac
  done
}

_owl_main() {
  local seg=() args=() flags=() reply=() found=() del=() over=() make=() chg=() ways=() moved=() back=() warn=() note=() blind=() empty=() grave=() top=() old=() new=()
  local -A kind=() size=() swap=()
  shopt -u nocasematch                                               # -a and -A are not the same option
  local w IFS=$' \t\n' mine=                                         # words are still split with your own IFS
  for w in find stat diff sed tar git lsblk realpath ps pgrep command_not_found_handle; do
    declare -F "$w" >/dev/null && { mine+=" $w "; unset -f "$w"; }    # look things up with the real tools
  done
  local why= what= flat= walk= stay_on= more=0 lines=0 sample= steps=0 frozen= human= last=ok last_before=ok count who= at_end= went= acts=
  local base_me=$EUID base_as= base_root= base_scrub= base_masked= base_login= base_lost= inner= began=$PWD strayed= depth=0 behind=
  _owl_walk_line "${OWL_TOK[@]}"
  (( steps > 1 )) && [[ ! $why && ! $went ]] && _owl_merge                # after a cd, the same name can be another file
  _owl_count; (( more && count + ${#note[@]} == 0 )) && [[ ! $why ]] && why="some of these files could not be read"
  (( steps > 1 && count > ${#blind[@]} )) && note+=("each part is judged on your files as they are now")
  (( more )) && [[ $behind ]] && note+=("this runs with $behind, so there may be more than I can see")
  if (( ${#empty[@]} )) && (( ${#del[@]} + ${#over[@]} + ${#chg[@]} + ${#moved[@]} + ${#warn[@]} )); then warn=("${empty[0]} is empty here" "${warn[@]}"); fi
  _owl_print
  [[ $OWL_PLAIN ]] || printf '=\n'                                     # tells the plugin that nothing broke on the way
  return 0
}

# ---- 5. The report: one row per line, "colour<tab>text" ------------------------------------------------------

_owl_say() { local t=${2//[$'\n\t']/?}; if [[ $OWL_PLAIN ]]; then printf '%s\n' "$t"; else printf '%s\t%s\n' "$1" "$t"; fi; }
_owl_human() { # bytes -> human
  local b=$1 u=0 d=0 U=(B KB MB GB TB)
  while (( b >= 1000 && u < 4 )); do d=$(( b % 1000 / 100 )); b=$(( b / 1000 )); (( u++ )); done
  if (( u )); then human="$b.$d ${U[u]}"; else human="$b B"; fi
}
_owl_line() { # colour verb path...
  local c=$1 verb=$2 p files=0 links=0 dirs=0 bytes=0 ask=() s; shift 2; (( $# )) || return
  for p in "$@"; do
    case ${kind[$p]} in
      d) (( dirs++ )) ;;
      '') if [[ -d $p && ! -L $p ]]; then (( dirs++ )); else (( files++ )); [[ -f $p ]] && ask+=("$p"); fi ;;
      l) if [[ $verb == creates ]]; then (( links++ )); else (( files++, bytes += ${size[$p]:-0} )); fi ;;
      *) (( files++ )); (( bytes += ${size[$p]:-0} )) ;;
    esac
  done
  if (( ${#ask[@]} )); then while read -r s; do (( bytes += s )); done < <(stat -c %s -- "${ask[@]}" 2>/dev/null); fi
  s=$verb; (( more )) && s+=" at least"
  (( files )) && { s+=" $files file"; (( files > 1 )) && s+=s; }
  (( links )) && { (( files )) && { (( dirs )) && s+=, || s+=" and"; }; s+=" $links link"; (( links > 1 )) && s+=s; }
  (( files + links && dirs )) && s+=" and"
  (( dirs )) && { s+=" $dirs folder"; (( dirs > 1 )) && s+=s; }
  [[ $verb != creates && $verb != cuts* ]] && (( bytes )) && { _owl_human $bytes; s+=" ($human)"; }
  s+=":"
  for p in "${@:1:5}"; do while [[ $p == ./*[!/]* ]]; do p=${p#./}; p=${p#"${p%%[!/]*}"}; done; [[ -n $HOME && $HOME != / && $p == "$HOME"/* ]] && p="~/${p#"$HOME"/}"; s+=" $p "; done
  (( $# > 5 )) && s+=" and $(( $# - 5 )) more"
  _owl_say "$c" "${s% }"
}
_owl_print() {
  local w i s now later left
  if [[ $BASHOWL_RAW ]]; then                                   # for the tests
    [[ $why ]] && { printf 'why\t%s\n' "$why"; return; }
    for w in "${del[@]}"; do printf 'del\t%s\n' "$w"; done; for w in "${over[@]}"; do printf 'over\t%s\n' "$w"; done
    for w in "${make[@]}"; do printf 'make\t%s\n' "$w"; done; for i in "${!chg[@]}"; do printf 'chg\t%s\t%s\n' "${chg[i]}" "${ways[i]}"; done
    for (( i = 0; i < ${#moved[@]}; i += 2 )); do printf 'move\t%s\t%s\n' "${moved[i]}" "${moved[i+1]}"; done
    for (( i = 0; i < ${#back[@]}; i += 2 )); do printf 'back\t%s\t%s\n' "${back[i]}" "${back[i+1]}"; done
    (( more )) && printf 'more\n'
    for w in "${blind[@]}"; do printf 'blind\t%s\n' "$w"; done
    for w in "${note[@]}"; do printf 'note\t%s\n' "$w"; done; for w in "${warn[@]}"; do printf 'warn\t%s\n' "$w"; done; return
  fi
  [[ $why == quiet ]] && return
  [[ $why ]] && { (( ${#empty[@]} )) && _owl_say r "${empty[0]} is empty here"
    (( ${#top[@]} )) && grave+=("includes top-level system folders: ${top[*]:0:6}")
    for w in "${grave[@]}"; do _owl_say r "$w"; done; _owl_say d "no preview: $why"; return; }
  for w in "${warn[@]}"; do _owl_say r "$w"; done
  _owl_line r deletes "${del[@]}"
  if (( ${#moved[@]} == 2 )); then _owl_say p "moves ${moved[0]} to ${moved[1]}"
  elif (( ${#moved[@]} == 4 )) && [[ ${moved[0]} == "${moved[3]}" ]]; then _owl_say p "${moved[0]} and ${moved[1]} change places"
  elif (( ${#moved[@]} )); then _owl_say p "moves $(( ${#moved[@]} / 2 )) items to ${moved[1]%/*}/"; fi
  _owl_line r overwrites "${over[@]}"
  if (( ${#back[@]} == 2 )); then _owl_say g "keeps the old ${back[0]#./} as ${back[1]#./}"
  elif (( ${#back[@]} )); then _owl_say g "keeps $(( ${#back[@]} / 2 )) old files under new names, such as ${back[1]#./}"; fi
  _owl_line g creates "${make[@]}"
  while (( ${#chg[@]} )); do                                               # one row for each kind of change
    what=${ways[0]} now=() later=() left=()
    for i in "${!chg[@]}"; do if [[ ${ways[i]} == "$what" ]]; then now+=("${chg[i]}"); else later+=("${chg[i]}") left+=("${ways[i]}"); fi; done
    chg=("${later[@]}") ways=("${left[@]}")
    if [[ $what == 'the text of' ]] && (( lines )); then
      s="changes $lines line"; (( lines > 1 )) && s+=s; s+=" in ${#now[@]} file"; (( ${#now[@]} > 1 )) && s+=s
      _owl_say y "$s: ${now[*]:0:5}"
      (( ${#old[@]} )) && _owl_say r "  - ${old[0]}"; (( ${#new[@]} )) && _owl_say g "  + ${new[0]}"
    elif [[ $what == @(throws|cuts|empties)* ]]; then _owl_line r "$what" "${now[@]}"
    else _owl_line y "changes $what" "${now[@]}"; fi
  done
  for w in "${blind[@]:0:3}"; do _owl_say d "$w"; done
  (( ${#blind[@]} > 3 )) && _owl_say d "and $(( ${#blind[@]} - 3 )) more parts of this line have no preview"
  for w in "${note[@]:0:3}"; do _owl_say d "$w"; done
}
