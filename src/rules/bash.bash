# bash: runs a script, or with -c the code after it, which is previewed when no other option is there
# kind: 5
# options: -e, -i, -l, -u, -v, -x, --login, --noprofile, --norc, --posix, -o pipefail
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ bash -c 'rm a.log'
#   deletes 1 file (10 B): a.log
#   $ bash -c 'cd old; rm a.log; touch new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ bash -c "rm -rf $nothing/"
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ bash -c 'x=a.log; rm $x'
#   no preview: an earlier part of this line sets a variable first
#   $ bash -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ bash -c 'aws s3 rm x'
#   bashowl doesn't know aws, so it can't say what this does
#   $ bash -c 'cat a.log' > new
#   creates 1 file: new
#   $ bash -c 'cat a.log'
#   $ bash -ec 'rm a.log; rm b.log'
#   runs this code: rm a.log; rm b.log
#   $ bash old/a.log
#   runs old/a.log, and bashowl can't look inside
#   $ bash
#   opens bash, and what you type in there decides what changes

_owl_bash() {
  last=unknown; _owl_plainly "$@" || return
  _owl_reads || _owl_runs
}

# ---- What looks into code, for everything that gives some to a shell ----

# Looks into code that another shell would run, as with sudo bash -c '...'. This goes on in a copy of its own, because that shell has neither
# our variables nor our options, and it may go to another folder. What it finds comes back as: a list's name, how many words, the words.
_owl_code() { # shell code
  local r=() i k end before_steps=$steps
  (( depth < 4 )) || { why="this is too deep inside other commands"; return; }
  [[ -x $1 || $1 != */* ]] || { _owl_fails "there is no $1"; return; }
  ran=$2; readarray -d '' -t r < <(_owl_other_shell "$@")
  [[ ${#r[@]} -gt 0 && ${r[-1]} == done ]] || { why="this took too long, or something went wrong"; return; }
  for (( i = 0; i < ${#r[@]} - 1; i = end )); do
    end=$(( i + 2 + r[i+1] )); (( end > i + 2 )) || continue                # an array is slow when it is read back and forth
    case ${r[i]} in
      kinds) for (( k = i + 2; k < end; k += 3 )); do kind[${r[k]}]=${r[k+1]} size[${r[k]}]=${r[k+2]}; done ;;
      why | last | sample | behind | acts) printf -v "${r[i]}" %s "${r[i+2]}" ;;
      more | lines | steps) printf -v "${r[i]}" %s $(( ${r[i]} + r[i+2] )) ;;
      *) local -n _into=${r[i]}; _into+=("${r[@]:i+2:r[i+1]}") ;;
    esac
  done
  (( ${#r[@]} && steps > before_steps )) && (( steps-- ))                  # this whole command counts once more at its end
}
_owl_meets() { # file : a > or >> has opened it before this code starts. Does the code work on it, too?
  local p words keys=()
  [[ $acts ]] || (( m[0] + m[1] + m[2] + m[3] + m[4] > n[0] + n[1] + n[2] + n[3] + n[4] )) || return   # rm x changes nothing when x is not there, but > x makes it
  if [[ $ran != *["*?[~\$\`"]* && $ran != *"${1##*/}"* && ! $ran =~ (^|[^[:alnum:]_])(cd|find|git)([^[:alnum:]_]|$) ]]; then
    read -r -d '' -a words <<<"${ran//[\'\";&|()<>]/ }"
    words+=("${del[@]:n[0]}" "${over[@]:n[1]}" "${make[@]:n[2]}" "${chg[@]:n[3]}" "${moved[@]:n[4]}")
    for p in "${words[@]}"; do [[ -L ${p%"${p##*[!/]}"} ]] && words+=("$(realpath -m -- "$p")"); done     # rm -r link/ empties the folder behind it
    _owl_once "$1" "${words[@]}" || return 0
    for p in "${keys[@]:1}"; do [[ ${keys[0]}/ == "$p"/* ]] && break; p=; done; [[ $p ]] || return
  fi
  why="the code may work on $1 too, and the shell opens that first"
}
_owl_send() { printf '%s\0' "$1" $(( $# - 1 )) "${@:2}"; }
_owl_other_shell() { # shell code : runs in the copy
  local _w _names=() _p
  del=() over=() make=() chg=() ways=() moved=() back=() warn=() note=() blind=() empty=() grave=() top=() old=() new=() more=0 lines=0 steps=0 acts= prev= last=ok last_before=ok frozen= args=() redir=()
  base_me=$me base_as=$as base_root=$root base_scrub=$scrub base_masked=$masked base_login=${as:+$login} base_lost=$lost inner=1 began=$PWD; (( depth++ ))
  _owl_enter "$@" && { reply=(); if bashowl split "$2"; then _owl_walk_line "${reply[@]}"; else why="more than one line is not covered yet"; fi; }
  [[ $strayed ]] && _owl_anchor 0 0 0 0 0 0 0 0
  for _p in "${del[@]}" "${over[@]}" "${make[@]}" "${chg[@]}" "${moved[@]}" "${back[@]}"; do [[ ${kind[$_p]} ]] && _names+=("$_p" "${kind[$_p]}" "${size[$_p]}"); done
  _owl_send kinds "${_names[@]}"
  for _w in del over make chg ways moved back warn note blind empty grave top old new; do local -n _list=$_w; _owl_send $_w "${_list[@]}"; done
  for _w in last more lines sample steps behind acts; do _owl_send $_w "${!_w}"; done; [[ $why ]] && _owl_send why "$why"
  printf 'done\0'
}
_owl_enter() { # shell code : takes on the variables and options that this shell would have
  local w=$1 c=$2 names=() f IFS=:
  [[ $w == */* ]] || for f in $PATH; do [[ -f ${f:-.}/$w && -x ${f:-.}/$w ]] && { w=${f:-.}/$w; break; }; done; IFS=$' \t\n'
  if [[ $w -ef $BASH || $w -ef /bin/bash ]]; then w=bash; elif [[ $w -ef /bin/dash || $w -ef /usr/bin/dash ]]; then w=dash; fi
  case $w:${1##*/} in
    bash:bash) ;;
    dash:* | bash:sh) # sh knows less than bash, and reads some of this in another way
      [[ $c != *@('{'|'['|'?'|'&>'|'>&'[!0-9-]|"$'"|'<<<'|'<('|'>('|'|&'|'~+'|'~-'|'+=')* && ! $c =~ (^|[;&|[:space:]])(time|builtin|source|function|select|coproc|declare|typeset|let|shopt|pushd|popd)([[:space:]]|$) ]] || { why="sh may read this in another way than bash"; return 1; } ;;
    *) why="bashowl does not know the shell $1"; return 1 ;;
  esac
  for w in BASHOPTS SHELLOPTS BASH_ENV POSIXLY_CORRECT; do [[ ! $scrub && ${!w@a} == *x* ]] && { why="$w changes how the other shell works"; return 1; }; done
  while [[ $c =~ \$\{?[!#]?([A-Za-z_][A-Za-z0-9_]*)(.*)$ ]]; do names+=("${BASH_REMATCH[1]}") c=${BASH_REMATCH[2]}; done
  for w in $(compgen -A function); do [[ $w == _owl_* || ! $scrub && $(declare -Fp "$w" 2>/dev/null) == 'declare -'*x* ]] || unset -f "$w"; done
  [[ $scrub ]] && mine=
  bashowl forget; [[ $lean ]] && unset TMPDIR
  [[ $2 == *"~-"* || $lost && $2 == *"~+"* ]] && { why="~+ or ~- is only known once it runs"; return 1; }
  for w in "${names[@]}"; do
    case $w in
      HOME) [[ $home ]] && continue ;; PWD) [[ $lost ]] || continue ;; USER | LOGNAME) [[ $scrub && $home ]] && continue ;;
      PATH | SHELL | TERM | MAIL | UID | EUID | PPID | GROUPS | *RANDOM | SECONDS | EPOCH* | LINENO | SHLVL | OLDPWD | LANG* | LC_* | HOST* | MACHTYPE | OSTYPE | BASH* | OPT* | IFS | PS4 | SUDO_* | DOAS_* | PKEXEC_* | XDG_* | DBUS_* | INVOCATION_ID | DISPLAY | XAUTHORITY) ;;
      *) [[ $given != *" $w "* ]] || { why="$w is set just for this command"; return 1; }
         [[ $scrub ]] || { ! grep -qsE "^(export )?$w=" /etc/environment && continue; }
         reply=(); bashowl expand "\"\$$w\""; [[ ! ${reply[0]} && ! ( $scrub != sudo && $goes ) ]] && ! grep -qsE "^(export )?$w=" /etc/environment && continue
         why="${scrub:-$outside} may not pass \$$w on"; return 1 ;;
    esac
    why="\$$w is only known once it runs"; return 1
  done
  empty=(); [[ $scrub ]] && bashowl forget all
  [[ $home ]] && HOME=$home; [[ $scrub ]] && USER=$login LOGNAME=$login
  shopt -u dotglob extglob failglob globstar nocaseglob nocasematch nullglob; shopt -s globasciiranges; set +f +C -B
}
_owl_anchor() { # where the lists began : a name relative to this folder is written out, because the line goes on in another one
  local _name _i _p _q _at=("$@") _j=0
  for _name in del over make chg moved '' '' back; do
    if [[ $_name ]]; then
      local -n _list=$_name
      for (( _i = _at[_j]; _i < ${#_list[@]}; _i++ )); do
        _p=${_list[_i]} _q=$_p; [[ $_p == /* ]] || _q=${PWD%/}/${_p#./}
        [[ $whole ]] || _q=${_q#"${from:-$began}"/}; [[ $_q != "$_p" ]] || continue; _list[_i]=$_q; [[ ${kind[$_p]} ]] && kind[$_q]=${kind[$_p]} size[$_q]=${size[$_p]}; [[ ${swap[$_p]} ]] && swap[$_q]=1
      done
    fi
    (( ++_j ))
  done
  for _i in "${!args[@]}"; do [[ ${args[_i]} == /* ]] || args[_i]=$PWD/${args[_i]}; done
}

# In code that runs as somebody else, a wildcard stands for what they can see. Is that what we see too?
_owl_unseen() { # word
  local d=. f=("${reply[@]}") ok=; [[ $1 == */* ]] && d=${1%/*} && d=${d:-/}
  if [[ $d != *[*?[]* ]] && bashowl expand "$d"; then
    ok=1; for d in "${reply[@]}"; do [[ -d $d ]] || { _owl_hidden "$d/x" && return 1; continue; }; [[ -r $d && -x $d ]] && _owl_may rx "$d" || ok=; done
  fi
  reply=("${f[@]}"); [[ $ok ]] || why="bashowl can't see what ${1:0:30} stands for there"; [[ $ok ]]
}
