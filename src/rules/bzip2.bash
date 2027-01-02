# bzip2: compresses files, and puts each new file in the place of the old one
# kind: 1
# options: -c, -d, -z, -f, -t, -k, -s, -q, -1, -9, -v, -h, --stdout, --decompress, --compress, --force, --test, --keep, --small,
#     --quiet, --exponential, --repetitive-best, --repetitive-fast, --fast, --best, --verbose, --help
# declined: -L, -V, --version, --license
# folder: mkdir -p old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo 1 > 'my file'; echo old > c.log; bzip2 -k c.log; echo new > c.log; ln -s a.log link; echo 5 > hard; ln hard hard2; echo nothing > broken.bz2; echo 7 > secret; chmod 0 secret; echo 8 > web.tar; bzip2 web.tar; mv web.tar.bz2 web.tbz
# examples:
#   $ bzip2 a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.bz2
#   the new file holds what was in the old one
#   $ bzip2 -k a.log b.log
#   creates 2 files: a.log.bz2  b.log.bz2
#   $ bzip2 c.log
#   c.log.bz2 exists, so bzip2 leaves it alone
#   $ bzip2 -f c.log
#   deletes 1 file (4 B): c.log
#   overwrites 1 file (42 B): c.log.bz2
#   the new file holds what was in the old one
#   $ bzip2 -d web.tbz
#   deletes 1 file (39 B): web.tbz
#   creates 1 file: web.tar
#   the new file holds what was in the old one
#   $ bzip2 -d broken.bz2
#   broken.bz2 is not a file bzip2 can unpack
#   $ bzip2 -df broken.bz2
#   no preview: broken.bz2 is not a file from bzip2, and -f may copy it as it is
#   $ bzip2 -f c.log.bz2
#   c.log.bz2 already ends in .bz2, so bzip2 refuses
#   $ bzip2 old
#   old is a folder, so bzip2 skips it
#   $ bzip2 link
#   link is a link, and bzip2 skips those without -f
#   $ bzip2 -f link
#   deletes 1 file (5 B): link
#   creates 1 file: link.bz2
#   the new file holds what was in the old one
#   $ bzip2 hard
#   hard has a second name, and bzip2 skips such files without -f
#   $ bzip2 secret nofile
#   you may not read secret
#   nofile does not exist
#   $ bzip2 -- "my file"
#   deletes 1 file (2 B): my file
#   creates 1 file: my file.bz2
#   the new file holds what was in the old one
#   $ bzip2 -c a.log > new
#   creates 1 file: new
#   $ bzip2 -t c.log.bz2
#   $ bzip2 -ct c.log.bz2
#   bzip2 stops with an error: -c and -t do not go together
#   $ bzip2 --outfile a.log
#   bzip2 stops with an error: it does not know --outfile

_owl_bunzip2() { local un_=1; _owl_bzip2 "$@"; }
_owl_bzip2() {
  _owl_load gzip && _owl_installed || return
  local w tells= job=z only= force= keep= recurse= plain= un= all out T e i p k file sound names=()
  local o= look=() order=() deep=() keys=(); local -A now=() had=() hard=() path=()
  [[ $un_ ]] && job=d
  for w in BZIP2 BZIP; do _owl_environment "$w" || return; [[ ${reply[0]} ]] && { why="bzip2 also takes options from $w here"; return; }; done
  _owl_pack_all "$@" || return; all=("${reply[@]}")
  for w in "${all[@]}"; do                                                  # a name can come before an option, and every -- is skipped
    if [[ $w == -- ]]; then plain=1; elif [[ $w != -* || $plain ]]; then names+=("$w"); fi
  done
  for w in "${all[@]}"; do                                                  # letters first, then the long options
    [[ $w == -- ]] && break; [[ $w == -[!-]* ]] || continue
    for (( i = 1; i < ${#w}; i++ )); do
      case ${w:i:1} in
        c) only=c ;; [zdt]) job=${w:i:1} ;; f) force=1 ;; k) keep=1 ;; [sqv1-9]) ;; h) return ;; [VL]) tells=1 ;;
        *) [[ $tells ]] && break 2; _owl_fails "$cmd stops with an error: it does not know $w"; return ;;
      esac
    done
  done
  for w in "${all[@]}"; do
    case $w in
      --) break ;; --stdout) only=c ;; --decompress) job=d ;; --compress) job=z ;; --test) job=t ;; --force) force=1 ;; --keep) keep=1 ;;
      --small | --quiet | --exponential | --repetitive-best | --repetitive-fast | --fast | --best | --verbose) ;; --help) return ;; --version | --license) tells=1 ;;
      --*) [[ $tells ]] && break; _owl_fails "$cmd stops with an error: it does not know $w"; return ;;
    esac
  done
  [[ $tells ]] && { last=maybe; (( ${#names[@]} )) && why="with -V or -L, the bzip2 of Fedora goes on with the files and others stop"; return; }
  args=("${names[@]}"); [[ $job == z ]] || un=1
  [[ $job == t && $only ]] && { _owl_fails "$cmd stops with an error: -c and -t do not go together"; return; }
  if (( ! ${#args[@]} )); then args=(-) only=${only:-c}; else for w in "${args[@]}"; do [[ $w == - ]] && { why="a file with the name - is not covered yet"; return; }; done; fi
  [[ $job == t ]] && only=t
  if [[ $only ]]; then _owl_pack_reads bzip2; return; fi
  _owl_pack_start || return
  for (( i = 0; i < ${#args[@]}; i++ )); do
    p=${args[i]} k=${keys[i]} e=
    _owl_pack_is "$p" "$k"
    for w in .bz2 .bz .tbz2 .tbz; do [[ $p == *"$w" ]] && { e=$w; break; }; done
    [[ ${p##*/} == "$e" && $un ]] && { why="a name such as $p is not covered yet"; return; }
    [[ $T == o && $force ]] && { why="$p is not a regular file"; return; }
    _owl_pack_source "$force" || { [[ $why ]] && return; continue; }
    if [[ ! $un ]]; then
      [[ $e ]] && { _owl_fails "$p already ends in $e, so $cmd refuses"; continue; }
      out=$p.bz2
    elif [[ $e ]]; then out=${p%"$e"}; [[ $e == .t* ]] && out+=.tar
    else out=$p.out; note+=("$p does not end in .bz2, so $cmd adds .out to the name"); fi
    _owl_pack_is "$out" "${k%/*}/${out##*/}"
    if [[ $T && ! $force ]]; then _owl_fails "$out exists, so $cmd leaves it alone"; continue
    elif [[ $T == d ]]; then why="$out is a folder, and $cmd deletes it if it is empty"; return
    elif [[ $T == l && ! -e $out ]] && _owl_hidden "$(realpath -m -- "$out")"; then return
    elif [[ $T && $T != new ]] && ! { [[ $T != l || -e $out ]] && _owl_may r "$out"; }; then _owl_fails "$cmd cannot replace $out"; continue; fi
    [[ ! $force && ${hard[$p]} ]] && { _owl_fails "$p has a second name, and $cmd skips such files without -f"; continue; }
    _owl_pack_put || return
  done
  _owl_pack_end bzip2 -t
}
