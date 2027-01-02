# zstd: compresses files. It keeps the old file, unless you add --rm
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -q, -v, -n, -C, -r, -T2, -T0, -M128, -B1000, -19, -1, -h, -H, -V, -o new, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --quiet, --verbose, --rm, --ultra, --long, --long=27, --fast, --fast=3,
#     --adapt, --check, --no-check, --sparse, --no-sparse, --no-progress, --progress, --content-size, --no-content-size, --single-thread,
#     --threads=2, --threads 2, --memory=128MB, --memlimit=128MB, --memlimit-decompress=128MB, --rsyncable, --size-hint=9,
#     --stream-size=9, --compress-literals, --no-compress-literals, --no-dictID, --zstd=strategy=3, --format=zstd,
#     --output-dir-flat old, --output-dir-flat=old, --priority=rt, --auto-threads=logical, --pass-through, --asyncio, --no-asyncio, -b1, -p,
#     --jobsize=1M, --block-size=1M, --target-compressed-block-size=2000, --row-match-finder, --no-row-match-finder, --help, --version
# declined: --train, --train-cover, --train-fastcover, --train-legacy, --patch-from=a.log, --patch-apply=a.log, --filelist=names,
#     --trace=x, --output-dir-mirror=old, --output-dir-flat=new, --exclude-compressed, --rm -c
# folder: mkdir -p old logs; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo old > c.log; zstd -q c.log; echo new > c.log; ln -s a.log link; echo nothing > broken.zst; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; zstd -q --rm web.tar; mv web.tar.zst web.tzst; echo 1 > logs/x; echo 2 > logs/y
# examples:
#   $ zstd a.log
#   creates 1 file: a.log.zst
#   $ zstd -19 --rm a.log "my file"
#   deletes 2 files (12 B): a.log  my file
#   creates 2 files: a.log.zst  my file.zst
#   each new file holds what was in the old one
#   $ zstd c.log
#   overwrites 1 file (17 B): c.log.zst
#   c.log.zst exists, so zstd asks first
#   $ zstd -q c.log
#   c.log.zst exists, so zstd leaves it alone
#   $ zstd -f c.log
#   overwrites 1 file (17 B): c.log.zst
#   $ zstd a.log -o b.log
#   overwrites 1 file (11 B): b.log
#   b.log exists, so zstd asks first
#   $ zstd a.log b.log -o new
#   no preview: not every zstd does the same with several files and -o here
#   $ zstd -f a.log b.log -o new
#   creates 1 file: new
#   all of them go into that one file, one after the other
#   $ zstd -r logs --output-dir-flat=old
#   creates 2 files: old/x.zst  old/y.zst
#   $ zstd -d web.tzst
#   creates 1 file: web.tar
#   $ zstd -d broken.zst
#   broken.zst is not a file zstd can unpack
#   $ zstd c.log.zst
#   creates 1 file: c.log.zst.zst
#   $ zstd old
#   old is a folder, so zstd skips it
#   $ zstd link
#   link is a link, and zstd skips those without -f
#   $ zstd secret nofile
#   you may not read secret
#   nofile does not exist
#   $ cat a.log | zstd -o new
#   creates 1 file: new
#   $ cat a.log | zstd -o b.log
#   b.log exists, so zstd leaves it alone
#   $ zstd -c a.log > b.log
#   overwrites 1 file (11 B): b.log
#   > empties the file first
#   $ zstd -t c.log.zst
#   $ zstd --nope a.log
#   zstd stops with an error: --nope is not possible here

_owl_unzstd() { local un_=1; _owl_zstd "$@"; }
_owl_zstd() {
  _owl_load gzip && _owl_installed || return
  local bench= w v un=$un_ job= force= keep=1 recurse= only= to= into= hush=0 quiet= plain= dict= reads= all pass=() out T e i p k d file sound kept= end=.zst o where
  local look=() order=() deep=() keys=(); local -A now=() had=() hard=() path=()
  _owl_pack_all "$@" || return; all=("${reply[@]}") args=(); i=0
  while (( i < ${#all[@]} )); do
    w=${all[i++]} v=
    if [[ $plain || $w != -?* ]]; then args+=("$w"); continue; fi
    case $w in
      --) plain=1 ;; --list) job=l ;; --compress) un= job= ;; --decompress | --uncompress) un=1 job= ;; --test) job=t ;; --force) force=1 ;; --version | --help) args=(); return ;;
      --quiet) (( hush++ )) ;; --verbose) (( hush-- )) ;; --stdout) only=c to= ;; --keep) keep=1 ;; --rm) keep= ;;
      --ultra | --check | --no-check | --sparse | --no-sparse | --no-progress | --progress | --content-size | --no-content-size | --single-thread | --fast | --adapt | --priority=rt) ;;
      --train* | --trace* | --patch-* | --filelist* | --output-dir-mirror*) why="${w%%=*} is not covered yet"; return ;;
      --exclude-compressed) why="--exclude-compressed is not covered yet"; return ;;
      --max) w=$(command zstd -H 2>/dev/null); [[ $w == *--max* ]] || { _owl_fails "$cmd stops with an error: it does not know --max"; return; } ;;
      --threads | --memlimit-decompress | --memlimit | --memory | --block-size | --split | --jobsize | --maxdict | --dictID | --stream-size | --target-compressed-block-size | \
        --size-hint | --auto-threads) _owl_zstd_next || return; pass+=("$w=$v") ;;
      --output-dir-flat | --output-dir-flat=*) if [[ $w == *=* ]]; then v=${w#*=}; else _owl_zstd_next || return; fi; into=$v; [[ $v ]] || { _owl_fails "$cmd needs the name of a folder after --output-dir-flat"; return; } ;;
      --format=*) v=${w#*=}; end=.${v/#zstd/zst}; [[ $v == gzip ]] && end=.gz; pass+=("$w") ;;
      --*) pass+=("$w") ;;
      *) w=${w#-}
        while [[ $w ]]; do
          v=${w:0:1} w=${w:1}
          case $v in
            [0-9]) w=${w#"${w%%[!0-9]*}"}; [[ $w == [KMG]* ]] && { why="a level such as ${all[i-1]} is not covered yet"; return; } ;;
            [VHh]) args=(); return ;; z) un= job= ;; d) un=1 job= ;; c) only=c to= ;; f) force=1 ;; q) (( hush++ )) ;; v) (( hush-- )) ;; k) keep=1 ;; t) job=t ;; l) job=l ;; r) recurse=1 ;;
            b) job=b bench=1 ;; [nCSp]) ;;
            o | D) if [[ $w == =* ]]; then v=$v${w#=} w=; else k=$v; _owl_zstd_next || return; v=$k$v; fi
              if [[ $v == o* ]]; then to=${v:1} only=; else dict=${v:1}; fi ;;
            [MTBeisP]) [[ $w =~ ^[0-9]*([KMG](iB|B)?)? ]]; k=$BASH_REMATCH; (( ${#k} < 10 )) || { why="-$v$k is not covered yet"; return; }; [[ $v == M ]] && pass+=("-M$k"); w=${w#"$k"} ;;
            *) _owl_fails "$cmd stops with an error: it does not know -$v"; return ;;
          esac
        done ;;
    esac
  done
  [[ $dict ]] && pass+=(-D "$dict") looks=$dict
  (( ${#pass[@]} )) && { _owl_zstd_knows || return; }
  [[ $bench && $job != b ]] && { why="-b with -d or -z measures speed in some versions of zstd, and writes files in others"; return; }
  [[ $job == b ]] && { last=maybe; return; }
  if [[ $only || $job ]]; then
    [[ $only && ! $keep && ! $job ]] && { why="some versions of zstd delete the old file with --rm and -c"; return; }
    only=c; [[ $job ]] && un=1 only=$job; (( ${#args[@]} )) || args=(-); _owl_pack_reads zstd "${pass[@]}"; return
  fi
  [[ $to && $into ]] && { why="-o with --output-dir-flat is not covered yet"; return; }
  if [[ $into ]]; then [[ -d $into ]] || { why="$into is not a folder yet, and not every zstd makes it"; return; }; [[ $into == / ]] || into=${into%/}; fi
  if [[ $to ]]; then
    (( me != EUID )) && [[ ! -e $to ]] && _owl_hidden "$to" && return
    (( ${#args[@]} > 1 )) && [[ -d $to || $to == */* && ! -d ${to%/*}/ ]] && { why="zstd cannot write $to, and some versions ask something first"; return; }
    [[ -L $to && ! -e $to ]] && { why="$to is a broken link, and not every zstd does the same then"; return; }
    [[ -d $to ]] && { _owl_fails "$to is a folder, so $cmd cannot write to it"; return; }
    [[ $to == */* && ! -d ${to%/*}/ ]] && { _owl_fails "there is no folder ${to%/*}, so $cmd cannot write $to"; return; }
    [[ -e $to && ! -f $to || $to == /dev/* ]] && { why="$to is not a regular file"; return; }
  fi
  if (( ! ${#args[@]} )) || [[ "${args[*]}" == - ]]; then _owl_zstd_input; return; fi
  _owl_pack_start || return
  [[ $dict ]] && for p in "${args[@]}"; do [[ $p -ef $dict ]] && { why="zstd stops when it comes to $dict, because that is also its dictionary"; return; }; done
  if [[ $to ]] && (( ${#args[@]} > 1 )); then _owl_zstd_one; return; fi
  w=$into; [[ $to ]] && { w=.; [[ $to == */* ]] && w=${to%/*}/; }
  [[ $w ]] && { where=$(realpath -- "$w"); where=${where%/}; }
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} e=
    _owl_pack_is "$p" "$k"
    if [[ $T == l && ! $force ]]; then note+=("$p is a link, and $cmd skips those without -f"); [[ $recurse ]] && last=maybe; continue; fi
    kept=1; _owl_pack_source 1 || { [[ $why ]] && return; continue; }
    if [[ $to ]]; then out=$to
    elif [[ $un ]]; then
      _owl_zstd_ends "$p" || { [[ $why ]] && return; _owl_fails "$p does not end in .zst, so $cmd skips it"; continue; }
      out=${p%"$e"}; [[ $e == .t* ]] && out+=.tar
    else out=$p$end; fi
    [[ $into ]] && out=${into%/}/${out##*/}
    o=${where-${k%/*}}/${out##*/}
    [[ $o == "$k" ]] && { _owl_fails "$cmd refuses to write over the file it reads"; continue; }
    _owl_pack_is "$out" "$o"
    if [[ ${deep[i]} && $T && ! $into ]] && { [[ ! $un ]] || _owl_zstd_ends "$out"; }; then why="what happens to $out depends on the order of the files in that folder"; return; fi
    [[ $T == l && -d $out ]] && T=d
    case $T in
      d) (( ${#args[@]} > 1 )) && { why="$out is a folder, and some versions of zstd then crash before they come to the other files"; return; }
        _owl_fails "$out is a folder, so $cmd leaves $p"; continue ;;
      [flo])
        [[ $out -ef $p ]] && { why="$out and $p are the same file"; return; }
        [[ $T == o || ! -e $out ]] && { why="$out is not a regular file, and not every zstd does the same then"; return; }
        _owl_may r "$out" || { why="you may not read $out, and some versions of zstd then leave it alone"; return; }
        [[ $force ]] || _owl_zstd_asks "$out" || { [[ $why ]] && return; continue; } ;;
    esac
    _owl_pack_put || return
  done
  [[ $kept || ${#args[@]} -eq 0 ]] || { last=fail; [[ $recurse ]] && last=maybe; }
  [[ $recurse && $last == ok && ${#order[@]} -eq 0 ]] && last=maybe           # with nothing to do, some versions wait for input
  _owl_pack_end "$cmd" -tq "${pass[@]}"
}
_owl_zstd_next() { # v becomes the word after an option
  (( i < ${#all[@]} )) || { _owl_fails "$cmd needs one more word after $w"; return 1; }
  v=${all[i++]}; [[ $v != -* ]] || { _owl_fails "$cmd stops with an error: after $w comes $v, which starts with a dash"; return 1; }
}
_owl_zstd_ends() { # name : e becomes the ending zstd knows it by, if any
  for e in .zst .tzst .gz .tgz .lzma .xz .txz .lz4 .tlz4; do
    [[ ${1##*/} == ?*"$e" ]] || continue; [[ $e == *zst ]] && return
    reads=${reads:-$(command zstd -H 2>/dev/null)}; case $e in .gz | .tgz) e=gzip$e ;; .lzma) e=lzma$e ;; *xz) e=xz$e ;; *) e=lz4$e ;; esac
    [[ $reads == *"--format=${e%.*}"* ]] && { e=.${e#*.}; return; }; break                   # Fedora's reads only its own files
  done; e=
  [[ ${1##*/} == .@(t|)@(zst|gz|lzma|xz|lz4) ]] && why="a name such as $1 is not covered yet"
  [[ $1 == *.zstd ]] && why="not every zstd knows the ending .zstd"; return 1
}
_owl_zstd_asks() { # name : it is there already
  if (( hush > 0 )); then _owl_fails "$1 exists, so $cmd leaves it alone"; return 1; fi
  [[ $stdin && $stdin != /dev/null ]] || [[ $prev == @('|'|'|&') ]] && { why="$1 exists, and $cmd takes what it reads as the answer"; return 1; }
  [[ $stdin ]] && { _owl_fails "$1 exists, so $cmd leaves it alone"; return 1; }
  note+=("$1 exists, so $cmd asks first"); last=maybe
}
_owl_zstd_input() { # packs what comes in. Only with -o does that end up in a file
  if [[ ! $to ]]; then _owl_pack_input; return; fi; last=unknown
  [[ $stdin || $force ]] || { _owl_fails "$cmd needs a name, or something to read"; return; }
  [[ $un ]] && { why="what $cmd unpacks comes from somewhere else, so it is only known once it runs"; return; }
  args=("$to")
  if [[ ! -e $to ]]; then make+=("$to"); elif [[ $force ]]; then over+=("$to"); swap[$to]=1; else _owl_fails "$to exists, so $cmd leaves it alone"; fi
}
_owl_zstd_one() { # -o with several files: all go into one
  [[ $force && $keep ]] || { why="not every zstd does the same with several files and -o here"; return; }
  for p in "${args[@]}"; do
    [[ $p == "$to" || $p -ef $to ]] && { why="$to is also among the files $cmd reads"; return; }
    [[ -f $p ]] && _owl_read "$p" || { why="$p cannot be read, and then $to holds only the others"; return; }
    look+=("$p")
  done
  keep=1 out=$to p=$to now[$to]=new order=("$to") path[$to]=$to; [[ -e $to ]] && had[$to]=1
  [[ $un ]] || look=()
  _owl_pack_end "$cmd" -tq "${pass[@]}"; note+=("all of them go into that one file, one after the other")
}
_owl_zstd_knows() { # lets the real one read these options, with nothing to do. Most take a value, and not every version knows all of them
  local w; timeout -s KILL .3 "$cmd" -z "${pass[@]}" -qc &>/dev/null </dev/null && return
  for w in "${pass[@]}"; do [[ $w == -D ]] && break; timeout -s KILL .3 "$cmd" -z "$w" -qc &>/dev/null </dev/null || { _owl_fails "$cmd stops with an error: $w is not possible here"; return 1; }; done
  [[ $dict && ! -r $dict ]] && (( me != EUID )) && { why="you may not read $dict"; return 1; }
  [[ $dict ]] && { _owl_fails "$cmd cannot use $dict"; return 1; }
  _owl_fails "$cmd stops with an error: these options do not go together"; return 1
}
