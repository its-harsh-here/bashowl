# ln: gives a file a second name, or makes a link to it
# kind: 1
# options: -b, -d, -f, -F, -i, -L, -n, -P, -s, -s -r, -S .bak, -t old, -T, -v, --backup, --backup=numbered, --directory, --force, --interactive, --logical,
#     --no-dereference, --no-target-directory, --physical, --symbolic, -s --relative, --suffix=.bak, --target-directory=old, --verbose
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log; ln -s old link; echo 1 > 'my file'
# examples:
#   $ ln a.log new
#   creates 1 file: new
#   new and a.log are then one file with two names
#   $ ln -s a.log new
#   creates 1 link: new
#   new leads to a.log
#   $ ln -s b.log old/new
#   creates 1 link: old/new
#   old/new leads nowhere: there is no old/b.log
#   $ ln -sr b.log old/new
#   creates 1 link: old/new
#   old/new leads to b.log
#   $ ln -s a.log b.log
#   b.log exists, so ln will refuse without -f
#   $ ln -sf a.log b.log
#   overwrites 1 file (11 B): b.log
#   b.log leads to a.log
#   $ ln -sb a.log b.log
#   keeps the old b.log as b.log~
#   creates 1 link: b.log
#   b.log leads to a.log
#   $ ln -s a.log b.log old
#   creates 1 link: old/b.log
#   old/a.log exists, so ln will refuse without -f
#   old/b.log would lead to itself
#   $ ln -s 'my file' new
#   creates 1 link: new
#   new leads to my file
#   $ ln -s old new
#   creates 1 link: new
#   new leads to old
#   $ ln old new
#   old is a folder, and only files can have a second name. Use ln -s
#   $ ln -sfn nowhere link
#   overwrites 1 file: link
#   link leads nowhere: there is no nowhere
#   $ ln nofile new
#   nofile does not exist
#   $ ln -s a.log nofolder/new
#   there is no folder nofolder, so ln will refuse
#   $ ln -sf a.log a.log
#   a.log and a.log are the same file
#   $ ln a.log -- -odd
#   creates 1 file: -odd
#   -odd and a.log are then one file with two names

_owl_ln() {
  needs=folder
  _owl_load mv && _owl_getopt 'b/backup:: dF/directory f/force i/interactive L/logical n/no-dereference P/physical r/relative s/symbolic S:/suffix:
    t:/target-directory: T/no-target-directory v/verbose' "$@" || return
  local verb=ln f s t d to src dest into= sym= rel= logical= force= inter= same= alone= bak= end= bk asks= k at=0 keys=() real_src=() tdir=() many all=() mounted= mounts=(); local -A highest=() device=() seen=() landed=() goal=()
  for f in "${flags[@]}"; do
    case $f in
      --force) force=1 inter= ;; --interactive) inter=1 force= ;; --logical) logical=1 ;; --physical) logical= ;; --no-dereference) same=1 ;;
      --relative) rel=1 ;; --symbolic) sym=1 ;; --no-target-directory) alone=1 ;;
      --target-directory=*)
        (( ${#tdir[@]} )) && { _owl_fails "only one -t is allowed"; return; }
        tdir=("${f#*=}"); [[ -d $tdir ]] || { _owl_hidden "$tdir" || _owl_fails "${tdir:-an empty name} is not a folder, so ln will refuse"; return; } ;;
    esac
  done
  (( ${#args[@]} )) || { last=fail; return; }
  [[ $rel && ! $sym ]] && { _owl_fails "-r works only together with -s"; return; }
  [[ $alone && ( ${#tdir[@]} -gt 0 || ${#args[@]} -ne 2 ) ]] && { _owl_fails "ln -T takes two names and no -t"; return; }
  _owl_backups || return
  src=("${args[@]}")
  if (( ${#tdir[@]} )); then dest=$tdir into=1
  elif (( ${#args[@]} == 1 )); then dest=. into=1
  else
    dest=${args[-1]}; unset 'src[-1]'
    [[ -d $dest && ! $alone && ! ( $same && -L $dest ) ]] && into=1
  fi
  [[ $into && $same && -L $dest ]] || [[ ! $into && ${#src[@]} -gt 1 ]] && { _owl_hidden "$dest" || _owl_fails "$dest is not a folder, so ln will refuse"; return; }
  if [[ ! $into ]]; then
    [[ $dest == */ || ! $dest ]] && { _owl_hidden "$dest" || _owl_fails "${dest:-an empty name} is not a folder, so ln will refuse"; return; }
    [[ $dest == */* && ! -d ${dest%/*}/ ]] && { _owl_hidden "${dest%/*}" || _owl_fails "there is no folder ${dest%/*}, so ln will refuse"; return; }
  fi
  many=${#src[@]}; (( many > 1 )) && { _owl_once "${src[@]}" "$dest/." || return; real_src=("${keys[@]}"); }
  for s in "${src[@]}"; do
    k=${real_src[at++]} f=${s%"${s##*[!/]}"}; t=$dest; [[ $into ]] && t=${dest%/}/${f##*/}; d=.; [[ $t == */* ]] && d=${t%/*}/
    [[ $s ]] || { _owl_missing "$s"; continue; }
    if [[ $k && ! $sym ]]; then f=$k; while [[ $f == */* ]]; do [[ ${landed[$f]} ]] && { why="$s changes before it gets a second name"; return; }; f=${f%/*}; done; fi
    if [[ ! $sym ]]; then
      if [[ $logical && -L $s && ! -e $s ]]; then _owl_fails "$s is a broken link, so ln -L cannot follow it"; continue; fi
      [[ -e $s || -L $s ]] || { _owl_missing "$s"; continue; }
      [[ -d $s && ( $logical || ! -L $s ) ]] && { [[ $inter && ( -L $t || -e $t && ! -d $t || ${seen[$t]} ) ]] && _owl_has '' directory && asks=1; _owl_fails "$s is a folder, and only files can have a second name. Use ln -s"; continue; }
    fi
    to=$s; [[ $rel ]] && { to=$(realpath -m --relative-to="$(realpath -m -- "$d")" -- "$s") || { why="$s could not be looked up"; return; }; }
    if [[ -e $t || -L $t || ${seen[$t]} ]]; then
      if [[ ! $force$inter$bak ]]; then _owl_fails "$t exists${seen[$t]:+ by then}, so ln will refuse without -f"; continue; fi
      [[ -d $t && ! -L $t ]] && { _owl_fails "$t is a folder, so ln will refuse"; continue; }
      if [[ ${seen[$t]} ]]; then
        [[ $bak || $inter ]] && { why="two links would both become $t"; return; }
        if [[ $sym ]]; then seen[$t]=$to goal[$t]=$to; else _owl_fails "two sources share the name ${t##*/}, so ln will refuse the second"; fi; continue
      fi
      if [[ ! -L $t && $to -ef $t ]] || [[ ! $sym && ! $logical && -L $s && -L $t ]]; then
        _owl_once "$to" "$t" || return
        if (( ${#reply[@]} == 1 )); then
          if [[ $bak ]]; then [[ $sym ]]; else [[ $inter ]]; fi || { _owl_fails "$s and $t are the same file"; continue; }
          [[ ! $sym ]] && { asks=$inter; _owl_may w "$d" || _owl_fails "you may not change what is in $d"; continue; }
        elif [[ $sym && $force && ! $bak && $(stat -L -c %h -- "$to") == 1 ]]; then _owl_fails "$s and $t are the same file"; continue
        elif [[ ! $sym && ( ! -L $s || $logical ) && ! $bak ]]; then note+=("$t is $s already"); asks=$inter; continue
        elif [[ ! $sym && -L $s && ! $logical && "$(stat -c %d:%i -- "$s")" == "$(stat -c %d:%i -- "$t")" ]]; then why="$s and $t are one link with two names"; return; fi
      fi
      [[ $sym ]] || _owl_linkable "$s" "$d" "${logical:-1}" || { [[ $why ]] && return; continue; }
      [[ $inter ]] && asks=1
      if [[ $bak ]]; then _owl_backup "$t" || { [[ $why ]] && return; continue; }; [[ ${seen[$bk]} ]] && { why="$bk is also the name of a backup"; return; }; seen[$bk]=1 make+=("$t"); else over+=("$t"); fi
    else
      [[ $sym ]] || _owl_linkable "$s" "$d" "${logical:-1}" || { [[ $why ]] && return; continue; }
      make+=("$t")
    fi
    [[ $t == "${make[-1]-}" && ( $sym || ( -L $s && ! $logical ) ) ]] && kind[$t]=l
    seen[$t]=$to; [[ $k ]] && landed[${real_src[-1]}/${t##*/}]=1
    if [[ ! $sym ]]; then (( many == 1 )) && note+=("$t and $s are then one file with two names"); continue; fi
    [[ ${goal[$t]} ]] || all+=("$t"); goal[$t]=$to
  done
  (( ! ${#all[@]} )) || _owl_ln_leads || return
  [[ $asks ]] && note+=("it will ask before overwriting")
}
_owl_ln_leads() { # where do the new links in all lead? To nowhere, to themselves, or through each other
  local t d f i=0 k hit at here lost=0 self=(); local -A fresh=() trail=()
  _owl_once "${all[@]}" || return; here=$(builtin pwd -P); for k in "${keys[@]}"; do fresh[$k]=1; done; self=("${keys[@]}")
  for t in "${all[@]}"; do
    k=${self[i++]} f=${goal[$t]} d=; [[ $f != /* && $t == */* ]] && d=${t%/*}/; f=$d$f
    _owl_trail "$f"
    if [[ $hit && $hit != "$k" ]]; then why="one of these links would lead through another"; return 1; fi
    if [[ $hit ]] && (( ${#all[@]} == 1 )); then note+=("${t#./} would lead to itself")
    elif [[ $hit || ! -e $f ]]; then
      (( lost++ )) || if [[ $hit ]]; then note+=("${t#./} leads nowhere: it would lead to itself"); else note+=("${t#./} leads nowhere: there is no ${f#./}"); fi
    elif (( many == 1 )); then if [[ $rel ]]; then note+=("${t#./} leads to $s"); else note+=("${t#./} leads to ${f#./}"); fi; fi
  done
  (( lost > 1 )) && note+=("$(( lost - 1 )) more of these links lead nowhere"); return 0
}
_owl_trail() { # path : is one of the new links on the way there? Its full name goes into hit, and the way's end into at
  local d=${1%/*} rest=$1 p l hops=0; hit=
  if [[ $1 != */* || $1 == */ ]]; then d=
  elif [[ ${trail[$d]} ]]; then at=${trail[$d]} rest=${1##*/}; [[ $at == !* ]] && { hit=${at#!}; return; }
  elif [[ $d ]]; then _owl_trail "$d/"; trail[$d]=${hit:+!}${hit:-${at:-/}}; [[ $hit ]] && return; rest=${1##*/}
  fi
  if [[ ! $d ]]; then at=$here; [[ $1 == /* ]] && at=; fi
  at=${at%/}
  while [[ $rest ]]; do
    p=${rest%%/*}; if [[ $rest == */* ]]; then rest=${rest#*/}; else rest=; fi
    case $p in '' | .) continue ;; ..) at=${at%/*}; continue ;; esac
    p=$at/$p; [[ ${fresh[$p]} ]] && { hit=$p; return; }
    if [[ -L $p ]]; then
      (( ++hops > 40 )) && return; l=$(readlink -- "$p"); rest=$l/$rest; [[ $l == /* ]] && at=
    else at=$p; fi
  done
}
