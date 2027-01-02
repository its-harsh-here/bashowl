# xz: compresses files, and puts each new file in the place of the old one
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -S .x, -F xz, -C crc32, -0, -9, -e, -T 2, -q, -v, -Q, -h, -H, -V, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --to-stdout, --no-sparse, --suffix=.x, --format=auto, --check=sha256,
#     --ignore-check, --block-size=1MiB, --block-list=1MiB, --memlimit-compress=90%, --memlimit-decompress=90%, --memlimit=90%, -M 90%,
#     --memory=90%, --no-adjust, --threads=2, --flush-timeout=100, --extreme, --fast, --best, --lzma2=preset=1, --x86, --quiet,
#     --verbose, --no-warn, --info-memory, --help, --long-help, --version
# declined: --files, --files0, --files=names, --format=raw, --single-stream
# folder: mkdir -p old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo old > c.log; xz -T1 -k c.log; echo new > c.log; ln -s a.log link; echo 5 > hard; ln hard hard2; echo nothing > broken.xz; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; xz -T1 web.tar; mv web.tar.xz web.txz
# examples:
#   $ xz a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.xz
#   the new file holds what was in the old one
#   $ xz -9ek a.log "my file"
#   creates 2 files: a.log.xz  my file.xz
#   $ xz c.log
#   c.log.xz exists, so xz leaves it alone
#   $ xz -f c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (60 B): c.log.xz
#   the new file holds what was in the old one
#   $ xz -d web.txz
#   deletes 1 file (60 B): web.txz
#   creates 1 file: web.tar
#   the new file holds what was in the old one
#   $ xz --format=lzma a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.lzma
#   the new file holds what was in the old one
#   $ xz -d broken.xz
#   broken.xz is not a file xz can unpack
#   $ xz c.log.xz
#   c.log.xz already ends in .xz, so xz skips it
#   $ xz old
#   old is a folder, so xz skips it
#   $ xz link
#   link is a link, and xz skips those without -f
#   $ xz hard
#   hard has a second name, and xz skips such files without -f
#   $ xz secret nofile
#   you may not read secret
#   nofile does not exist
#   $ xz --threads=many a.log
#   xz stops with an error: --threads=many is not possible here
#   $ xz -T0 -c a.log > new
#   creates 1 file: new
#   $ xz -l c.log.xz
#   $ xz -t c.log.xz

_owl_unxz() { local un_=1; _owl_xz "$@"; }
_owl_lzma() { local kind_=lzma; _owl_xz "$@"; }
_owl_unlzma() { local un_=1 kind_=lzma; _owl_xz "$@"; }
_owl_xz() {
  _owl_load gzip && _owl_installed || return
  local w un=$un_ only= force= keep= recurse= quiet= single= form=${kind_:-auto} suffix= pass=() odd= follow= ends out T e i p k file sound
  local o= group= groups= look=() order=() deep=() keys=(); local -A now=() had=() hard=() path=()
  if [[ $kind_ ]] && ! [[ $(realpath -- "$(type -P "$cmd")") == */xz ]]; then why="bashowl does not know this version of $cmd"; return; fi
  for w in XZ_DEFAULTS XZ_OPT; do
    _owl_environment "$w" || return
    [[ ${reply[0]} =~ ^[[:space:]]*((-[0-9evq]+|-T[0-9]+|--threads=[0-9]+|--(fast|best|extreme|quiet|verbose))[[:space:]]*)*$ ]] || { why="xz also takes options from $w here"; return; }
  done
  _owl_getopt 'z/compress d/decompress /uncompress t/test l/list k/keep f/force c/stdout /to-stdout /single-stream /no-sparse S:/suffix: /files:: /files0:: F:/format:
    C:/check: /ignore-check /block-size: /block-list: /memlimit-compress: /memlimit-decompress: /memlimit-mt-decompress: M:/memlimit: /memory: /no-adjust T:/threads: /no-sync
    /flush-timeout: e/extreme 0123456789/best /fast /lzma1:: /lzma2:: /x86:: /arm:: /armthumb:: /arm64:: /powerpc:: /ia64:: /sparc:: /riscv:: /delta:: /filters: /filters1:
    /filters2: /filters3: /filters4: /filters5: /filters6: /filters7: /filters8: /filters9: /filters-help q/quiet v/verbose Q/no-warn /robot /info-memory h/help H/long-help V/version' "$@" || { _owl_pack_order "$@"; return; }
  for w in "${flags[@]}"; do
    case $w in
      --compress) un= only=${only#[tl]} ;; --decompress | --uncompress) un=1 only=${only#[tl]} ;; --test) un=1 only=t ;; --list) un=1 only=l ;;
      --stdout | --to-stdout) single+=c ;; --keep) keep=1 ;; --force) force=1 ;; --no-warn) quiet=1 ;; --single-stream) single+=s ;;
      --suffix=*) suffix=${w#*=}; [[ ! $suffix || $suffix == */* ]] && { _owl_fails "$cmd stops with an error: a suffix cannot be ${suffix:-empty}"; return; } ;;
      --files*) why="$cmd reads names from ${w#*=} here, and that is not covered yet"; return ;;
      --format=*) form=${w#*=}; [[ $form == alone ]] && form=lzma; [[ $form == raw ]] && { why="--format=raw is not covered yet"; return; }; pass+=("$w") odd=1 ;;
      --long-help | --filters-help | --info-memory | --help | --version) break ;;
      --best | --fast | --extreme | --quiet | --verbose) ;;
      *) pass+=("$w") odd=1 ;;
    esac
  done
  if [[ $odd ]] && ! _owl_xz_knows; then return; fi
  [[ $w == --@(long-help|filters-help|info-memory|help|version) ]] && { args=(); return; }
  if [[ ! $only && $single == *c* ]]; then only=c; elif [[ ! $only && $single == *s* ]]; then why="not every xz does the same with --single-stream here"; return; fi
  (( ${#args[@]} )) || args=(-)
  if [[ $only ]]; then _owl_pack_reads "$cmd" "${pass[@]}"; [[ $quiet && $last == fail ]] && last=maybe; return; fi      # with -Q, a warning is no error
  _owl_pack_start || return
  [[ $form == auto && ! $un ]] && form=xz
  case $form in xz) ends='.xz .txz' ;; lzma) ends='.lzma .tlz' ;; esac; [[ $un ]] && ends='.xz .txz .lzma .tlz .lz'
  follow=$force$keep
  if [[ $keep && ! $force ]]; then
    for p in "${args[@]}"; do [[ -L $p || ${hard[$p]} || -u $p || -g $p || -k $p ]] && { w=$(command xz --version 2>/dev/null); [[ $w == *' 5.2.'[0-5]* ]] && { why="with -k, some builds of this old xz skip files such as $p"; return; }; break; }; done
  fi
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} e=
    _owl_pack_is "$p" "$k"
    _owl_pack_source "$follow" || { [[ $why ]] && return; continue; }
    if [[ ! $follow ]]; then
      if [[ -u $p || -g $p ]]; then _owl_fails "$p runs with the rights of its owner or group, and $cmd skips such files without -f"; continue; fi
      _owl_pack_plain || continue
    fi
    for w in $ends; do [[ ${p##*/} == ?*"$w" ]] && { e=$w; break; }; done
    [[ ! $e && $suffix && ${p##*/} == ?*"$suffix" ]] && e=$suffix
    [[ $e == .lz && $suffix != .lz ]] && { w=$(command xz --long-help 2>/dev/null); [[ $w == *lzip* ]] || e=; }
    if [[ $un ]]; then
      [[ $e ]] || { _owl_fails "$p does not end in .xz, so $cmd skips it"; continue; }
      out=${p%"$e"}; [[ $e == .t[xl]z && $e != "$suffix" ]] && out+=.tar
    else
      [[ $e ]] && { _owl_fails "$p already ends in $e, so $cmd skips it"; continue; }
      out=$p${suffix:-.$form}
    fi
    _owl_pack_is "$out" "${k%/*}/${out##*/}"
    if [[ $T && $T != new && ! $force ]]; then _owl_fails "$out exists, so $cmd leaves it alone"; continue
    elif [[ $T == d ]]; then _owl_fails "$out is a folder, so $cmd leaves $p"; continue; fi
    _owl_pack_put || return
    (( ! me )) || { _owl_load chmod && ! _owl_member "$(stat -L -c %g -- "$p")" && group=1; }   # xz then can't give the new file the same group, and warns
  done
  _owl_pack_end "$cmd" -t "${pass[@]}"
  [[ ( $quiet && $last == fail ) || ( $group && $last == ok ) ]] && last=maybe
}
_owl_xz_knows() { # lets the real one read these options, with nothing to do. Most take a value, and not every version knows all of them
  local w run=(-zc); [[ $un ]] && run=(--info-memory)
  XZ_OPT='' XZ_DEFAULTS='' timeout -s KILL .3 "$cmd" "${pass[@]}" "${run[@]}" &>/dev/null </dev/null && return
  for w in "${pass[@]}"; do XZ_OPT='' XZ_DEFAULTS='' timeout -s KILL .3 "$cmd" "$w" "${run[@]}" &>/dev/null </dev/null || { _owl_fails "$cmd stops with an error: $w is not possible here"; return 1; }; done
  _owl_fails "$cmd stops with an error: these options do not go together"; return 1
}
