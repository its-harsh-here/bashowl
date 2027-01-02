# gzip: compresses files, and puts each new file in the place of the old one
# kind: 1
# options: -a, -c, -d, -f, -h, -k, -l, -L, -n, -N, -q, -r, -S .x, -t, -v, -V, -b 12, -1, -9, --ascii, --stdout, --to-stdout, --decompress,
#     --uncompress, --force, --help, --keep, --list, --license, --no-name, --name, --quiet, --silent, --recursive, --suffix=.x, --synchronous,
#     --test, --verbose, --version, --fast, --best, --bits=12, --rsyncable, --presume-input-tty
# declined: -S x, --suffix=.GZ, --lzw
# folder: mkdir -p old logs/in empty; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo 2 > ./-odd; echo old > c.log; gzip -k c.log; echo new > c.log; ln -s a.log link; echo 3 > logs/x; echo 4 > logs/in/y; gzip -k logs/x; echo 5 > hard; ln hard hard2; echo 6 > stuck; chmod 4755 stuck; echo nothing > broken.gz; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; gzip web.tar; mv web.tar.gz web.tgz
# examples:
#   $ gzip a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.gz
#   the new file holds what was in the old one
#   $ gzip -9v a.log b.log
#   deletes 2 files (21 B): a.log  b.log
#   creates 2 files: a.log.gz  b.log.gz
#   each new file holds what was in the old one
#   $ gzip -k a.log
#   creates 1 file: a.log.gz
#   $ gzip c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (30 B): c.log.gz
#   c.log.gz exists, so gzip asks first
#   the new file holds what was in the old one
#   $ gzip -f c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (30 B): c.log.gz
#   the new file holds what was in the old one
#   $ gzip -d web.tgz
#   deletes 1 file (30 B): web.tgz
#   creates 1 file: web.tar
#   the new file holds what was in the old one
#   $ gzip -r logs
#   deletes 2 files (4 B): logs/x  logs/in/y
#   overwrites 1 file (24 B): logs/x.gz
#   creates 1 file: logs/in/y.gz
#   logs/x.gz exists, so gzip asks first
#   each new file holds what was in the old one
#   $ gzip -d broken.gz
#   broken.gz is not a file gzip can unpack
#   $ gzip c.log.gz
#   c.log.gz already ends in .gz, so gzip leaves it
#   $ gzip old
#   old is a folder, so gzip skips it
#   $ gzip link
#   link is a link, and gzip skips those without -f
#   $ gzip hard
#   hard has a second name, and gzip skips such files without -f
#   $ gzip -f stuck
#   stuck runs with the rights of its owner or group, and gzip skips such files
#   $ gzip secret
#   you may not read secret
#   $ gzip "my file" ./-odd nofile
#   deletes 2 files (4 B): my file  -odd
#   creates 2 files: my file.gz  -odd.gz
#   nofile does not exist
#   each new file holds what was in the old one
#   $ gzip *.txt
#   nothing matches *.txt
#   $ gzip -c a.log > b.log
#   overwrites 1 file (11 B): b.log
#   > empties the file first
#   $ gzip -c a.log > a.log.gz && rm a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.gz
#   each part is judged on your files as they are now
#   $ gzip -t c.log.gz
#   $ gzip -l c.log.gz
#   $ gzip -c a.log | wc -c
#   $ gzip -y a.log
#   gzip stops with an error: it does not know -y

_owl_gunzip() { un_=1 _owl_gzip "$@"; }
_owl_gzip() {
  local w un=$un_ force= keep= only= names= recurse= quiet= suffix=.gz e i p k d T out sound asked= say
  local look=() order=() deep=() keys=() o=; local -A now=() had=() hard=() path=()
  _owl_installed && _owl_getopt 'a/ascii c/stdout /to-stdout d/decompress /uncompress f/force hH?/ k/keep l/list L/license n/no-name N/name q/quiet /silent r/recursive
    S:/suffix: /synchronous t/test v/verbose V/ b:/bits: 123456789/fast /best /rsyncable /presume-input-tty /lzw' "$@" || { _owl_pack_order "$@"; return; }
  for w in "${flags[@]}"; do
    case $w in
      --stdout | --to-stdout) only=${only:-c} ;; --list) only=l un=1 ;; --test) only=t un=1 ;;
      --decompress | --uncompress) un=1 ;; --force) force=1 ;; --keep) keep=1 ;; --no-name) names= ;; --name) names=1 ;; --recursive) recurse=1 ;; --quiet | --silent) quiet=1 ;;
      --suffix=*) suffix=${w#*=}
        [[ $suffix =~ ^\.[a-z0-9]{1,20}$ && ! ( .taz.tgz == *"${suffix#.}" && $suffix != @(.z|.gz) ) ]] || { why="a suffix such as ${suffix:-nothing} is not covered yet"; return; } ;;
      --bits=*) [[ ${w#*=} =~ ^[0-9]+$ ]] || { _owl_fails "$cmd stops with an error: -b needs a number"; return; } ;;
      --lzw) why="--lzw is not covered yet"; return ;;
      --license | -[hH?V]) args=(); return ;;                               # it prints that and stops
    esac
  done
  (( ${#args[@]} )) || args=(-)
  if [[ $only ]]; then _owl_pack_reads gzip; return; fi
  _owl_pack_start || return
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} d=${deep[i]} say=
    _owl_pack_is "$p" "$k"
    if [[ ! $T && $un ]] && ! _owl_gzip_ends "$p"; then                     # gunzip a.log finds a.log.gz
      for e in "$suffix" .gz .z -z .Z; do _owl_pack_is "$p$e" "$k$e"; [[ $T ]] && { p+=$e k+=$e; break; }; done
      [[ $T == d && $recurse ]] && { why="$p is a folder, and $cmd may go into it"; return; }
      [[ $T == f && $(stat -c %h -- "$p" 2>/dev/null) != 1 ]] && hard[$p]=1
    fi
    [[ $T == new && ! $un && ! $force ]] && _owl_gzip_ends "$p" && continue
    _owl_pack_source "$force" "$recurse" || { [[ $why ]] && return; continue; }
    if [[ -u $p || -g $p ]]; then _owl_fails "$p runs with the rights of its owner or group, and $cmd skips such files"; continue; fi
    [[ ! $force ]] && { _owl_pack_plain "with -f" || continue; }
    _owl_gzip_ends "$p"
    if [[ $un ]]; then
      if [[ ! $e ]]; then
        if [[ $quiet ]]; then last=maybe; elif [[ ! $recurse || " ${flags[*]} " == *" --verbose "* ]]; then _owl_fails "$p does not end in $suffix, so $cmd skips it"; fi; continue
      fi
      out=${p:0:${#p}-${#e}}; [[ ${e,,} == .t[ag]z ]] && out+=.tar
      if [[ $names ]]; then
        w=$(LC_ALL=C command gzip -lN -- "$p" 2>/dev/null); w=${w#*$'\n'}
        [[ $w =~ ^\ *-?[0-9]+\ +-?[0-9]+\ +-?[0-9.]+%\ ([^$'\n']+)$ ]] || { why="the name inside $p could not be read"; return; }
        w=${BASH_REMATCH[1]}; out=${w##*/}; [[ $p == */* ]] && out=${p%/*}/$out
      fi
    elif [[ $e && ! $force ]]; then [[ $recurse ]] || note+=("$p already ends in $e, so $cmd leaves it"); continue
    else out=$p$suffix; fi
    _owl_pack_is "$out" "${k%/*}/${out##*/}"
    if [[ $d && $T ]] && { [[ ! $un && $force ]] || [[ $un ]] && _owl_gzip_ends "$out"; }; then why="what happens to $out depends on the order of the files in that folder"; return; fi
    case $T in
      d) [[ $un ]] && { why="$out is a folder, so $cmd cannot unpack $p"; return; }
        [[ $force || $stdin ]] || note+=("$out exists, so $cmd asks first")
        _owl_fails "$out is a folder, so $cmd leaves $p"; continue ;;
      [flo]) [[ $force ]] || { _owl_pack_asks "$out" || continue; } ;;
    esac
    _owl_pack_put || return
  done
  _owl_pack_end gzip -t
}
_owl_gzip_ends() { # name : e becomes the ending gzip knows it by, if any
  local s b=${1##*/}
  for s in "$suffix" .gz .z .taz .tgz -gz -z _z; do [[ ${b,,} == ?*"$s" ]] && { e=${b: -${#s}}; return; }; done; e=; return 1
}

# ---- What gzip, bzip2, xz and zstd have in common ---------------------------------------------------------------------------
# Each goes through its names in order. now[key] says what a name holds by then: nothing when it is gone, new when this command made it.
# In the loop p is the name, k its full path, out the new name, and keep says that the old file stays.

_owl_pack_order() { # words... : one of them is no option. But with -V or -h before it, the tool stops there and all is well
  [[ $last == fail && " $*" == *' -'*[VLhH?]* ]] && why="$cmd may stop at one of these options before it comes to the wrong one"
}
_owl_pack_all() { # words... : all of them go into reply, but not so many that looking at each takes too long
  _owl_all "$@" || return; (( ${#reply[@]} <= 1500 )) || { why="more than 1500 names are too many to check one by one"; return 1; }
}
_owl_installed() { looks=.; type -P "$cmd" >/dev/null || { _owl_fails "$cmd is not installed here"; return 1; }; }
_owl_pack_start() { # looks up the names in args, in one go, and with recurse what is in the folders among them
  local p q i r=() f=() a=() b=()
  for p in "${args[@]}"; do [[ $p == - ]] && { (( ${#args[@]} > 1 )) && why="- among other names is not covered yet"; args=(); _owl_pack_input; return 1; }; done
  _owl_once "${args[@]}" || return
  if [[ $recurse ]]; then
    [[ $force ]] && (( ${#args[@]} > 1 )) && { _owl_pack_apart || return; }
    for i in "${!args[@]}"; do
      p=${args[i]}
      if [[ -d $p && ( ! -L $p || $force ) && ${#a[@]} -lt 500 ]]; then
        [[ $p == */ ]] || p+=/; _owl_under "$p"; [[ $p == -* ]] && p=./$p
        for q in "${found[@]:1:500}"; do
          [[ ${kind[$q]} == d ]] && continue
          [[ ${kind[$q]} == l && $force ]] && { why="the link $q in a folder is not covered yet with -f"; return 1; }
          a+=("$q") b+=("${keys[i]}/${q#"$p"}"); deep[${#a[@]}-1]=1
        done
        (( ${#found[@]} > 501 )) && more=1 last=maybe
      else a+=("$p") b+=("${keys[i]}"); fi
    done
    args=("${a[@]}") keys=("${b[@]}")
  fi
  for p in "${args[@]}"; do [[ -f $p && ! -L $p ]] && f+=("$p"); done
  (( ${#f[@]} )) || return 0
  readarray -t r < <(stat -c %h -- "${f[@]}" 2>/dev/null)
  (( ${#r[@]} == ${#f[@]} )) || { why="these files could not be looked up"; return 1; }
  for i in "${!r[@]}"; do [[ ${r[i]} == 1 ]] || hard[${f[i]}]=1; done
}
_owl_pack_apart() { # with -r and -f it also goes through links to folders, so two names can lead to the same files
  local p i k; for i in "${!args[@]}"; do
    p=${args[i]}; [[ -L ${p%"${p##*[!/]}"} && -d $p ]] || continue; p=$(realpath -- "$p")
    for k in "${!args[@]}"; do
      [[ $i == "$k" || $p/ != "${keys[k]}"/* && ${keys[k]}/ != "$p"/* && ! ${args[k]} -ef $p ]] || { why="${args[i]} and ${args[k]} lead to the same files"; return 1; }
    done
  done
}
_owl_pack_screen() { # does its output go to the screen?
  local i; [[ $sep == '|'* && $sep != '||' ]] && return 1
  for (( i = 0; i < ${#redir[@]}; i += 2 )); do [[ ${redir[i]} == '>'* ]] && return 1; done; return 0
}
_owl_pack_input() { if [[ $un ]] || _owl_pack_screen; then last=maybe; else last=unknown; fi; } # what comes in may be damaged, and the screen gets nothing packed
_owl_pack_is() { # name key : T says what is there by then: f, d, l, o for anything else, new, or nothing
  if [[ ${now[$2]+x} ]]; then T=${now[$2]}; elif [[ -L $1 ]]; then T=l; elif [[ -d $1 ]]; then T=d; elif [[ -f $1 ]]; then T=f; elif [[ -e $1 ]]; then T=o; else T=; fi
}
_owl_pack_source() { # goes-through-links quiet-about-links : can it read p, a regular file? Otherwise it goes on with the next name
  local q=$p
  [[ ${deep[i]} && ${now[$k]+x} ]] && { why="$p is named twice, by itself and with its folder"; return 1; }
  case $T in
    '') _owl_missing "$p"; return 1 ;;
    new) why="$p is made by this same command"; return 1 ;;
    l) if [[ ! $1 ]]; then _owl_fails "$p is a link, and $cmd skips those without -f"; return 1; fi
      [[ -e $p ]] || { if [[ $un ]]; then why="$p is a broken link"; else _owl_fails "$p is a broken link"; fi; return 1; }
      q=$(realpath -- "$p"); [[ ${now[$q]+x} ]] && { why="$p leads to a file this same command changes"; return 1; } ;;
  esac
  if [[ -d $q ]]; then _owl_fails "$p is a folder, so $cmd skips it"; return 1
  elif [[ ! -f $q ]]; then _owl_fails "$p is not a regular file, so $cmd skips it"; return 1
  fi
  _owl_read "$p"; case $? in 1) _owl_fails "you may not read $p"; return 1 ;; 2) [[ ! $un ]] || { why="you may not read $p, so I cannot look inside"; return 1; } ;; esac
  file=$q
}
_owl_pack_plain() { # what-else : most skip a file with a second name, and one with the sticky bit
  if [[ -k $p ]]; then _owl_fails "$p has the sticky bit, and $cmd skips such files without -f"; return 1
  elif [[ ${hard[$p]} ]]; then _owl_fails "$p has a second name, and $cmd skips such files without -f"; return 1; fi
}
_owl_pack_asks() { # name : it is there already. Only someone at the keyboard can say yes
  if [[ $stdin ]]; then _owl_fails "$1 exists, so $cmd leaves it alone"; return 1; fi
  note+=("$1 exists, so $cmd asks first"); last=maybe
}
_owl_pack_put() { # p becomes out. o is its full path, unless it stays in the same folder
  local o=${o:-${k%/*}/${out##*/}}
  [[ ${now[$o]} ]] && { why="$cmd would write $out twice"; return 1; }
  [[ $o == "$k" ]] && { why="$out is the name it has already"; return 1; }
  (( ${#out} > 200 )) && { why="a name as long as $out is not covered yet"; return 1; }
  if [[ ! ${now[$o]+x} ]]; then order+=("$o") path[$o]=$out; [[ $T ]] && had[$o]=1; fi
  now[$o]=new; [[ $un ]] && look+=("$file")
  [[ $keep ]] && return
  order+=("$k") path[$k]=$p had[$k]=1 now[$k]=
}
_owl_pack_end() { # tool options... : what has changed in the end? The tool itself says first whether the files it unpacks are whole
  local q n=${#del[@]} named=${#args[@]}; sound=ok args+=("${look[@]}")                       # gunzip a reads a.gz
  if (( ${#look[@]} )); then
    _owl_pack_whole "$@" -- "${look[@]/#-/./-}"
    case $?$1 in 0*) ;; 2gzip) why="gzip warns about $p, so this is not sure"; return ;; 137* | 124*) note+=("only right if ${look[1]+none of these files}${look[1]-"$p"} is ${look[1]-not }damaged: that takes too long to check") ;; *) sound=bad ;; esac
    if [[ $sound == bad ]]; then
      [[ $1 == bzip2 && $force ]] && { why="${look[1]-"$p"}${look[1]+one of these files} is not a file from bzip2, and -f may copy it as it is"; return; }
      (( named > 1 )) && { why="one of these files is damaged or something else, and $cmd may stop there"; return; }
      (( ${#had[@]} > ${#look[@]} )) || [[ $keep && ${#had[@]} != 0 ]] && { why="$p is damaged or something else, and $cmd may delete $out all the same"; return; }
      _owl_fails "$p is not a file $cmd can unpack"; return
    fi
  fi
  for q in "${order[@]}"; do
    if [[ ${now[$q]} ]]; then if [[ ${had[$q]} ]]; then over+=("${path[$q]}"); swap[${path[$q]}]=1; else make+=("${path[$q]}"); fi
    elif [[ ${had[$q]} ]]; then del+=("${path[$q]}"); fi
  done
  (( more && ${#order[@]} + ${#note[@]} == 0 )) && { why="bashowl can't look at all of these files, and $cmd has nothing to do with the ones it sees"; return; }
  needs=folder args+=("${path[@]}")
  if (( ${#del[@]} - n > 1 )); then note+=("each new file holds what was in the old one"); elif (( ${#del[@]} > n )); then note+=("the new file holds what was in the old one"); fi
}
_owl_pack_reads() { # tool options... : it only writes to the screen or a pipe. Whether that goes well matters when more comes after it
  local p q e a=("${args[@]}") i; last=unknown
  if [[ $only == c && ! $un && $1 != zstd && ( $1 != gzip || ${a[0]} == - && ! $force ) ]] && _owl_pack_screen; then
    _owl_fails "$cmd does not write what it compresses to the screen; it needs a > and a name"; return
  fi
  for i in "${!a[@]}"; do
    p=${a[i]}
    if [[ $un && $1 == gzip && $p != - && ! -e $p && ! -L $p ]] && ! _owl_gzip_ends "$p"; then for e in "${suffix:-.gz}" .gz .z -z .Z; do [[ -e $p$e ]] && { args+=("$p$e") a[i]=$p$e; break; }; done; fi
  done
  [[ $sep == @('&&'|'||') ]] || return
  (( ${#a[@]} > 500 )) || [[ $1 == gzip && $un && $recurse ]] && { last=maybe; return; }
  for p in "${a[@]}"; do [[ $p == - || $p -ef /dev/stdin ]] && { last=maybe; return; }; done
  for i in "${!a[@]}"; do
    p=${a[i]}
    if [[ $recurse && -d $p || $1 == zstd* && -L $p && ! $force ]]; then last=maybe; return
    elif [[ ! -e $p ]]; then _owl_missing "$p"; return
    elif [[ -d $p ]]; then _owl_fails "$p is a folder, so $cmd skips it"; return
    elif [[ ! -f $p ]] || { [[ ! -r $p ]] && _owl_may r "$p"; }; then last=maybe; return
    elif ! _owl_may r "$p"; then _owl_fails "you may not read $p"; return
    elif [[ $1 == bzip2 && ! $un && $p == *@(.bz2|.bz|.tbz2|.tbz) ]]; then _owl_fails "$p already ends in .${p##*.}, so $cmd refuses"; return; fi
    [[ $only == c && -L $p ]] && a[i]=$(realpath -- "$p")
  done
  last=ok; [[ $un ]] || return
  _owl_pack_whole "$1" "-$([[ $only == l ]] && echo l || echo t)" "${@:2}" -- "${a[@]/#-/./-}"
  case $? in 0) ;; 124 | 137) last=unknown ;; *) if [[ $force || $quiet ]]; then last=maybe; else last=fail; fi ;; esac
}
_owl_pack_whole() { # tool options... names : lets the tool itself read the files it would unpack, for a moment
  GZIP='' BZIP2='' BZIP='' XZ_OPT='' XZ_DEFAULTS='' timeout -s KILL .2 "$@" &>/dev/null </dev/null
}
