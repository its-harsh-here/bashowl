# tar: packs and unpacks archives. Asks the real tar with -t what is in an archive, and with /dev/null as the archive what it would pack
# kind: 1
# options: -x, -f a.tar, --file=a.tar, --ungzip, --uncompress, -v, -vv, -p, -a, -i, -n, -s, -o, -B, -S, -l, -R, -m, -O, -P, -k, -w, -b 20,
#     -H ustar, -N 2001-01-01, --get, --extract, --verbose, --occurrence=1, --sparse, --sparse-version=1.0, --hole-detection=seek,
#     --check-device, --no-check-device, --level=0, --ignore-failed-read, --seek, --no-seek, --exclude=x, --exclude-backups,
#     --exclude-caches, --exclude-caches-all, --exclude-caches-under, --exclude-ignore=x, --exclude-ignore-recursive=x, --exclude-tag=x,
#     --exclude-tag-all=x, --exclude-tag-under=x, --exclude-vcs, --exclude-vcs-ignores, --exclude-from=/dev/null, -X /dev/null, --anchored,
#     --no-anchored, --ignore-case, --no-ignore-case, --wildcards, --no-wildcards, --wildcards-match-slash, --no-wildcards-match-slash,
#     --null, --no-null, --recursion, --no-recursion, --unquote, --no-unquote, --verbatim-files-from, --no-verbatim-files-from,
#     --add-file=a.log, -C old, --directory=old, --keep-directory-symlink, --keep-newer-files, --keep-old-files, --skip-old-files,
#     --overwrite, --overwrite-dir, --no-overwrite-dir, -U, --unlink-first, --recursive-unlink, --one-top-level, --one-top-level=top,
#     --remove-files, --ignore-command-error, --no-ignore-command-error, --to-stdout, --atime-preserve, --atime-preserve=replace,
#     --delay-directory-restore, --no-delay-directory-restore, --group=x, --owner=x, --owner-map=/dev/null, --group-map=/dev/null,
#     --mode=644, --mtime=2001-01-01, --touch, --no-same-owner, --no-same-permissions, --preserve-permissions, --same-permissions,
#     --numeric-owner, --sort=name, --preserve-order, --same-order, --acls, --no-acls, --selinux, --no-selinux, --xattrs, --no-xattrs,
#     --xattrs-exclude=x, --xattrs-include=x, --force-local, --rmt-command=x, --rsh-command=x, --blocking-factor=20, --read-full-records,
#     --ignore-zeros, --record-size=10240, --format=gnu, --old-archive, --portability, --posix, --pax-option=x=y, --auto-compress,
#     --no-auto-compress, --backup, --backup=numbered, --suffix=.old, --hard-dereference, --dereference, -h, --newer=2001-01-01,
#     --after-date=2001-01-01, --newer-mtime=2001-01-01, --one-file-system, --absolute-names, --strip-components=1, --transform=s/a/b/,
#     --xform=s/a/b/, --checkpoint, --checkpoint=10, --checkpoint-action=dot, --full-time, --index-file=names, --check-links,
#     --quoting-style=c, --quote-chars=x, --no-quote-chars=x, --block-number, --show-omitted-dirs, --show-transformed-names,
#     --show-stored-names, --totals, --utc, --warning=none, --interactive, --confirmation, -?, --help, --usage, --version, --show-defaults,
#     --show-snapshot-field-ranges, --restrict, --clamp-mtime, -V x, --label=x, -z, -j, -J, -Z, --gzip, --gunzip, --bzip2, --xz, --zstd,
#     --lzip, --lzma, --lzop, --compress, -I gzip, --use-compress-program=gzip, -W, --verify, -c, -t, -d, -r, -u, -A, --create, --list,
#     --diff, --compare, --append, --update, --catenate, --concatenate, --delete, --test-label, -T /dev/null, --files-from=/dev/null
# declined: --same-owner, -F ./x.sh, --info-script=./x.sh, --new-volume-script=./x.sh, -L 9, --tape-length=9, -M, --multi-volume,
#     --volno-file=x, -G, -g x, --incremental, --listed-incremental=x, -K a.log, --starting-file=a.log, -I ./x.sh, --to-command=./x.sh,
#     --checkpoint-action=exec=./x.sh
# folder: mkdir -p web/img old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo '<p>' > web/index.html; echo png > web/img/logo.png; tar cf a.tar a.log b.log; tar czf web.tgz web; echo '<h1>' > web/index.html; echo new > a.log; rm b.log; ln -s old link; echo 1 > 'my file'; echo 2 > -odd; mkdir -p shut/in; echo 1 > shut/in/f; tar cf shut.tar shut; echo 22 > shut/in/f; chmod 555 shut; echo v > v.log; cp v.log v.log.~1~; tar cf num.tar v.log.~1~ v.log; rm v.log.~1~
# examples:
#   $ tar -xf a.tar
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   $ tar xf a.tar -C old
#   creates 2 files: old/a.log  old/b.log
#   $ tar xf web.tgz --strip-components=1 -C old
#   creates 2 files and 1 folder: old/img  old/img/logo.png  old/index.html
#   $ tar xzf web.tgz web/img
#   overwrites 1 file (4 B): web/img/logo.png
#   $ tar xf a.tar nofile
#   nofile is not in a.tar
#   $ tar xf a.tar --wildcards '*.log' -C old
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   $ tar xkf a.tar
#   creates 1 file: b.log
#   a.log exists, so tar leaves it alone and reports an error
#   $ tar xf a.tar --skip-old-files
#   creates 1 file: b.log
#   a.log exists, so tar leaves it alone
#   $ tar xf num.tar --backup
#   no preview: the archive has backups with numbers in it too, and what --backup does then is not covered yet
#   $ tar xf a.tar --backup
#   overwrites 1 file (4 B): a.log
#   creates 2 files: a.log~  b.log
#   the old one stays as a.log~
#   $ tar xf web.tgz --one-top-level
#   overwrites 2 files (9 B): web/img/logo.png  web/index.html
#   $ tar xf shut.tar --recursive-unlink
#   no preview: you may not change what is in shut
#   $ tar xf a.tar -C nofolder
#   there is no folder nofolder, so tar will stop
#   $ tar xf nofile
#   nofile does not exist
#   $ tar xf *.zip
#   nothing matches *.zip
#   $ tar tf a.tar
#   $ tar xOf a.tar
#   $ tar cf old.tar web
#   creates 1 file: old.tar
#   $ tar czf a.tar web nofile
#   overwrites 1 file (10.2 KB): a.tar
#   nofile does not exist
#   $ tar cf old.tar
#   tar refuses to make an archive of nothing
#   $ tar cf web
#   tar refuses to make an archive of nothing
#   $ tar cf 'new one.tar' 'my file' ./-odd
#   creates 1 file: new one.tar
#   $ tar cf old.tar -odd
#   tar stops with an error: it does only one of -c -d at a time
#   $ tar cf old.tar --exclude='*.png' --remove-files web
#   deletes 1 file (5 B): web/index.html
#   creates 1 file: old.tar
#   web/img is not empty by then, so tar leaves it and reports an error
#   $ tar cf old.tar --remove-files web
#   deletes 2 files and 2 folders (9 B): web/img/logo.png  web/index.html  web  web/img
#   creates 1 file: old.tar
#   $ tar rf a.tar 'my file'
#   changes the end of 1 file (10.2 KB): a.tar
#   $ tar rf web.tgz a.log
#   web.tgz is compressed, and tar cannot change such an archive
#   $ tar f a.tar --delete b.log
#   changes what is in 1 file (10.2 KB): a.tar
#   takes out of it: b.log
#   $ tar Af a.tar web.tgz
#   no preview: web.tgz is not a plain archive, and tar may add rubbish or nothing
#   $ tar xvf a.tar | tail -1
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   tar stops halfway if what comes after the | stops reading
#   $ cat a.tar | tar x
#   no preview: the archive comes from somewhere else, so what is in it is only known once it runs
#   $ curl https://example.org/a.tgz | tar xz -C old
#   no preview: the archive comes from somewhere else, so what is in it is only known once it runs
#   $ tar xf a.tar --to-command=./x.sh
#   no preview: --to-command hands every file to another program, and nobody can know in advance what that does
#   $ tar cf box:a.tar web
#   no preview: tar takes box:a.tar for a file on another computer, unless you add --force-local
#   $ sudo tar xf a.tar -C /
#   creates 2 files: /a.log  /b.log

# Every long option of tar 1.34 and 1.35: its name, = when a word follows, =? when one may, and after the : the letter that means the same.
_owl_tar_long='catenate:A concatenate:A create:c delete diff:d compare:d append:r test-label list:t update:u extract:x get:x
check-device listed-incremental=:g incremental:G hole-detection= ignore-failed-read level= no-check-device no-seek seek:n occurrence=? sparse-version= sparse:S
add-file= directory=:C exclude= exclude-backups exclude-caches exclude-caches-all exclude-caches-under exclude-ignore= exclude-ignore-recursive= exclude-tag=
exclude-tag-all= exclude-tag-under= exclude-vcs exclude-vcs-ignores no-null no-recursion no-unquote no-verbatim-files-from null recursion files-from=:T unquote
verbatim-files-from exclude-from=:X anchored ignore-case no-anchored no-ignore-case no-wildcards no-wildcards-match-slash wildcards wildcards-match-slash
keep-directory-symlink keep-newer-files keep-old-files:k no-overwrite-dir one-top-level=? overwrite overwrite-dir recursive-unlink remove-files skip-old-files
unlink-first:U verify:W ignore-command-error no-ignore-command-error to-stdout:O to-command= atime-preserve=? clamp-mtime delay-directory-restore group= group-map=
mode= mtime= touch:m no-delay-directory-restore no-same-owner no-same-permissions numeric-owner owner= owner-map= preserve-permissions:p same-permissions:p same-owner
sort= preserve-order:s same-order:s acls no-acls no-selinux no-xattrs selinux xattrs xattrs-exclude= xattrs-include= force-local file=:f info-script=:F
new-volume-script=:F tape-length=:L multi-volume:M rmt-command= rsh-command= volno-file= blocking-factor=:b read-full-records:B ignore-zeros:i record-size= format=:H
old-archive portability:old-archive pax-option= posix label=:V auto-compress:a use-compress-program=:I bzip2:j xz:J lzip lzma lzop no-auto-compress zstd gzip:z
gunzip:z ungzip:z compress:Z uncompress:Z backup=? hard-dereference dereference:h starting-file=:K newer-mtime= newer=:N after-date=:N one-file-system
absolute-names:P suffix= strip-components= transform= xform=:transform checkpoint=? checkpoint-action= full-time index-file= check-links:l no-quote-chars=
quote-chars= quoting-style= block-number:R show-defaults show-omitted-dirs show-snapshot-field-ranges show-transformed-names show-stored-names:show-transformed-names
totals=? utc verbose:v warning= interactive:w confirmation:w help restrict usage version'

_owl_tar() {
  (( $# )) || { last=fail; return; }
  # job is what it does and f the archive. pass goes on to the real tar when we ask it for a list, and check holds what it should only look at
  local all=() pass=() check=() names=() job= jobs= f= files=0 dir=. named= many= picky= moves=0 late= newer= i=0 w o k v first bundle err=
  local order=() homes=() old= olds= nodirs= keep= unlink= backup= suffix= back= zip= zips= auto= prog= index= snap= incr= remove= ask= out= verify= perm= deref= touch= here= label= top= owner= loud= delay=
  for w in "$@"; do _owl_expand "$w" || return; all+=("${reply[@]}"); done
  if [[ " ${words[*]}" == *" "@(TAR_OPTIONS|TAPE|SIMPLE_BACKUP_SUFFIX|VERSION_CONTROL)=* || ${TAR_OPTIONS@a} == *x* && $TAR_OPTIONS ]]; then
    why="tar also takes options from a variable here"; return
  fi
  while (( i < ${#all[@]} )); do
    w=${all[i++]} first=
    if [[ $w == -- ]]; then
      for w in "${all[@]:i}"; do _owl_tar_name "$w"; done; break
    elif [[ $w == --* ]]; then
      _owl_tar_known "${w%%=*}" || { why="${w%%=*} is not covered yet"; return; }
      v=; [[ $w == *=* ]] && v=${w#*=}
      if [[ $w == *=* && $o != *=* ]]; then _owl_fails "tar stops with an error: ${w%%=*} takes no value"; return
      elif [[ $w != *=* && $o == *= ]]; then _owl_tar_next || return; fi
      _owl_tar_takes "${k:-${o%%=*}}"; [[ $why || $job == none ]] && break
    elif [[ $w == -?* || $i == 1 ]]; then                                   # letters. In the first word they need no dash, and then their values come after it
      [[ $w == -* ]] || first=1; bundle=${w#-}
      while [[ $bundle ]]; do
        k=${bundle:0:1} bundle=${bundle:1} v=
        case $k in
          [gCTXfFLbHVIKN]) if [[ ! $first && $bundle ]]; then v=$bundle bundle=; else _owl_tar_next || return; fi ;;
          [AcdrtuxGnSkUWOmpsMBiajJzZhPlRvwo?]) ;;
          *) why="-$k is not covered yet"; return ;;
        esac
        _owl_tar_takes "$k"; [[ $why || $job == none ]] && break 2
      done
    else _owl_tar_name "$w"; fi
  done
  [[ $why ]] && return; args=()
  if (( ${#check[@]} )) && ! w=$(_owl_tar_ask "${check[@]}" --version 2>&1 >/dev/null </dev/null); then
    _owl_tar_says "${w%%$'\n'*}"; _owl_fails "tar stops with an error: $err"; return
  fi
  if [[ $jobs == *' '*' '* ]]; then w="it does only one of$jobs at a time"
  elif [[ $zips == *' '*' '* ]]; then w="only one of$zips is possible"
  elif [[ $olds == *' '*' '* ]]; then w="only one of$olds is possible"
  elif [[ $job == none ]]; then return                                      # --help or --version
  elif [[ ! $job ]]; then w="it needs to know what to do, such as -x or -c"
  elif (( files > 1 )); then w="it takes only one archive, but -f comes $files times"
  elif [[ $snap && $newer ]]; then w="-g and $newer do not go together"
  elif _owl_tar_has --clamp-mtime && ! _owl_tar_has "--mtime=*"; then w="--clamp-mtime needs --mtime"
  elif [[ ! $named || $job != @(x|t|d|delete) ]] && _owl_tar_has "--occurrence*"; then w="--occurrence needs names, and -x, -t, -d or --delete"
  elif [[ $top ]] && _owl_tar_has -P; then w="--one-top-level and -P do not go together"
  elif [[ $top == '?' ]] && ! _owl_tar_top; then w="--one-top-level needs a name here"
  elif [[ $verify && $job == [xtd] ]]; then w="-W is only for writing an archive"
  elif [[ $zips && $job == @(A|r|u|delete) ]]; then w="it cannot change a compressed archive"
  elif [[ $job == [Aru] && ( $f == - || $files == 0 && ! $TAPE ) ]]; then w="it needs -f and the name of an archive"
  else w=; fi
  [[ $w && $index ]] && { why="tar stops with an error, but may write $index first"; return; }
  [[ $w ]] && { _owl_fails "tar stops with an error: $w"; return; }
  [[ $job != [td] ]] && _owl_tar_has "-K*" && { why="not every tar does the same with -K here"; return; }
  [[ $top && ( $job != [xt] || $named && ( $moves == 0 || $late ) ) ]] && { why="not every tar does the same with --one-top-level here"; return; }
  (( files )) || { f=-; [[ ${TAPE@a} == *x* && $TAPE ]] && f=$TAPE; }
  [[ $unlink ]] && old=unlink; [[ $out ]] && backup=
  [[ ! $here && ${f%%/*} == ?*:* ]] && { why="tar takes $f for a file on another computer, unless you add --force-local"; return; }
  [[ $top ]] && _owl_tar_has '--occurrence*' && { why="--occurrence and --one-top-level are not covered together"; return; }    # they make tar forget the rest of a folder
  [[ $top && $out ]] && { why="not every tar does the same with --one-top-level and -O"; return; }
  [[ $job == delete ]] && _owl_tar_has -i && { why="not every tar can take files out of an archive with -i"; return; }
  [[ $incr && $job != [ctd] ]] && { why="an incremental archive is only covered with -c"; return; }
  if [[ $backup ]]; then
    [[ $suffix ]] || suffix=${SIMPLE_BACKUP_SUFFIX:-'~'}; [[ $backup == '?' ]] && backup=${VERSION_CONTROL:-existing}
    case $backup in
      none | off) backup= ;; t | numbered) backup=numbered ;; nil | existing) backup=existing ;; never | simple) backup=simple ;;
      *) why="--backup=$backup is not covered yet"; return ;;
    esac
    [[ $suffix == */* ]] && { why="a suffix with a / in it is not covered yet"; return; }
  fi
  case $job in
    x) _owl_tar_unpack ;;
    c | r | u) _owl_tar_pack ;;
    A | delete) _owl_tar_change ;;
    t) _owl_tar_read ;;
    *) args=("$f"); [[ $job == d && $snap && ! -e $snap ]] && { _owl_tar_out "$snap" || return; }; last=maybe ;;                                           # only reads, and may find a difference
  esac
  [[ $loud && $sep == '|'* && ! $why && $job == @(x|c|r|u) && $last != fail ]] && note+=('tar stops halfway if what comes after the | stops reading')
  [[ $index && ! $why && $job != none ]] || return 0
  [[ $job == A ]] && order=("${names[@]}"); for w in "$f" "${order[@]}" "${make[@]:n[2]}" "${over[@]:n[1]}" "${del[@]:n[0]}"; do   # order: also what was there only for a moment
    [[ ${w#./} == "${index#./}" || $w -ef $index ]] && { why="tar would also write its list of names to $index"; return; }
  done
  _owl_tar_out "$index" || why=${why:-"tar cannot write $index, so it may stop"}
  return 0
}
_owl_tar_has() { # pattern : is such an option in pass? A file there stands behind --add-file=, so its name can't be taken for one
  local p; for p in "${pass[@]}"; do [[ $p == $1 ]] && return; done; return 1
}
_owl_tar_top() { # --one-top-level without a name : top becomes that of the archive without its ending
  top=${f%"${f##*[!/]}"}; top=${top##*/}
  case ${top##*.} in
    gz | Z | bz2 | lz | lzma | lzo | xz | zst) top=${top%.*}; [[ $top == ?*.tar ]] && top=${top%.tar} ;;
    tar | tgz | taz | taZ | tbz | tbz2 | tz2 | tlz | txz | tzst) top=${top%.*} ;;
    *) return 1 ;;
  esac
  [[ $top ]]
}
_owl_tar_known() { # --name : o becomes its entry and k its letter. A beginning is enough when only one option starts with it
  local e n=${1#--} hit=; o= k=
  for e in $_owl_tar_long; do
    [[ ${e%%[=:]*} == "$n" ]] && { hit=$e; break; }
    [[ $e == "$n"* ]] || continue
    if [[ ! $hit ]]; then hit=$e; elif [[ ${hit##*:} != "${e##*:}" && ${hit%=*} != "${e##*:}" ]]; then hit=-; fi
  done
  [[ $hit && $hit != - ]] || return
  o=${hit%%:*}; [[ $hit == *:* ]] && k=${hit#*:}; return 0
}
_owl_tar_next() { # v becomes the word after an option
  (( i < ${#all[@]} )) || { _owl_fails "tar needs one more word after $w"; return 1; }
  v=${all[i++]}
}
_owl_tar_name() { # a file to pack or unpack. --add-file means the same, and also works for a name that starts with a dash
  pass+=("--add-file=$1") names+=("$1"); [[ $named && $named != "$dir" ]] && many=1; [[ $named == "$dir" ]] || homes+=("$dir"); named=$dir
}
_owl_tar_file() { # a file tar reads names or patterns from
  if [[ $1 == - || -e $1 && ! -f $1 && ! $1 -ef /dev/null ]]; then why="tar reads names from ${1/#-/its input} here, and those are only known once it runs"; fi
}
_owl_tar_takes() { # option : notes what it means. v is its value
  case $1 in
    A | c | d | r | t | u | x | delete | test-label) k=-$1; [[ $1 == ??* ]] && k=--$1; [[ "$jobs " == *" $k "* ]] || jobs+=" $k"; job=$1 ;;
    \? | help | usage | version | show-defaults | show-snapshot-field-ranges) job=none ;;
    f) f=$v; (( files++ )) ;;
    C) [[ $v ]] || { why="-C without a name is not covered yet"; return; }
      if [[ $v == /* || $dir == . ]]; then dir=$v; else dir=${dir%/}/$v; fi; (( moves++ )); [[ $named ]] && late=1; pass+=("--directory=$v") ;;    # each -C starts from the one before it
    add-file) _owl_tar_name "$v" ;;
    T) _owl_tar_file "$v"; [[ $named && $named != "$dir" ]] && many=1; [[ $named == "$dir" ]] || homes+=("$dir"); named=$dir picky=-T pass+=("--files-from=$v")
      [[ -r $v ]] && LC_ALL=C command grep -aqE '^[[:space:]]*(-|\\)' -- "$v" && why="options inside $v are not covered yet" ;;
    X) _owl_tar_file "$v"; picky=-X pass+=("--exclude-from=$v") ;;
    k) _owl_tar_old -k keep ;; U) _owl_tar_old -U unlink ;; overwrite-dir) _owl_tar_old "--$1" ;; no-overwrite-dir) _owl_tar_old "--$1"; nodirs=1 ;;
    overwrite) _owl_tar_old "--$1" overwrite ;; skip-old-files) _owl_tar_old "--$1" skip ;; keep-newer-files) _owl_tar_old "--$1" keep-newer ;;
    recursive-unlink) unlink=1 ;; keep-directory-symlink) keep=1 ;;
    z) _owl_tar_zip gzip -z ;; j) _owl_tar_zip bzip2 -j ;; J) _owl_tar_zip xz -J ;; Z) _owl_tar_zip compress -Z ;;
    lzip | lzma | lzop | zstd) _owl_tar_zip "$1" "--$1" ;;
    I) _owl_tar_zip "$v" -I                                                 # only what we know, with options that can't name a file: to read an archive, we start it too
      [[ $v =~ ^(gzip|pigz|bzip2|pbzip2|lbzip2|xz|pixz|zstd|zstdmt|lzip|plzip|lzma|lzop|lz4|compress)(\ +(-[0-9dkqveT]+|--(long|fast|threads|adapt|ultra|best|extreme|rsyncable|decompress)(=[0-9]+)?))*$ ]] ||
        why="-I runs ${v:-another program}, and nobody can know in advance what that does" ;;
    a) auto=1 ;; no-auto-compress) auto= ;;
    backup) backup=${v:-${backup:-?}} ;; suffix) suffix=$v backup=${backup:-?} ;;
    g) snap=$v incr=1 ;; G) incr=1 ;;
    F | L | M | volno-file) why="an archive in several parts is not covered yet" ;;
    to-command) out="--to-command hands every file to another program, and nobody can know in advance what that does" ;;
    checkpoint-action) if [[ $v == exec* ]]; then why="--checkpoint-action runs another program"; else check+=("--$1=$v"); fi ;;
    index-file) index=$v ;; remove-files) remove=1 ;; w) ask=1 ;; O) out=1 ;; W) verify=1 ;; m) touch=1 ;;
    p) perm=1 ;; no-same-permissions) perm=0 ;; force-local) here=1 ;; h) deref=1 pass+=(-h) ;;
    owner-map | group-map) _owl_tar_file "$v"; check+=("--$1=$v") ;;
    atime-preserve | checkpoint | totals | quoting-style | warning | level) check+=("--$1${v:+=$v}") ;;
    K | N | H | V | b) [[ $v ]] || { why="an empty word after -$1 is not covered yet"; return; }
      pass+=("-$1$v"); [[ $1 == K ]] || check+=("-$1$v"); [[ $1 == N ]] && newer=-N; [[ $1 == [KN] ]] && picky=-$1; [[ $1 == V ]] && label=1 ;;
    exclude* | strip-components | transform | newer-mtime | occurrence) picky=--$1 pass+=("--$1${v:+=$v}"); [[ $1 == newer-mtime ]] && newer=--$1; [[ $1 == exclude* ]] || check+=("--$1${v:+=$v}") ;;
    one-top-level) picky=--$1 top=${v:-?}; [[ $v == [./]* || $v == *//* || /$v/ == */@(.|..)/* ]] && why="--$1=$v is not covered yet" ;;
    sort | hole-detection | sparse-version | mode | owner | group | mtime | pax-option | record-size | xattrs-*) pass+=("--$1=$v") check+=("--$1=$v") ;;
    v) loud=1 ;; delay-directory-restore) delay=1 ;; no-delay-directory-restore) delay= ;;
    same-owner) why="--same-owner is not covered yet" ;; no-same-owner) owner=0 ;;
    s | S | i | n | B | o | P) [[ $1 == o ]] && owner=0; pass+=("-$1") ;;
    null | no-null | unquote | no-unquote | *verbatim-files-from | *recursion | *anchored | *ignore-case | *wildcards* | one-file-system | clamp-mtime | old-archive | \
      posix | acls | selinux | xattrs | no-acls | no-selinux | no-xattrs | numeric-owner | no-seek | ignore-failed-read | hard-dereference) pass+=("--$1") ;;
  esac                                                                      # the others change only what it prints, or dates and owners
}
_owl_tar_old() { old=$2; [[ "$olds " == *" $1 "* ]] || olds+=" $1"; }       # what happens to a file that is in the way
_owl_tar_zip() { [[ $zips && $prog == "$1" ]] || zips+=" $2"; prog=$1 zip=$2; [[ $2 == -I ]] && zip+=$1; return 0; }
_owl_tar_ask() { # options... : the real tar. Its messages are in English, its letters are yours, and no variable gives it more options
  TAR_OPTIONS='' LC_CTYPE=${LC_ALL:-${LC_CTYPE:-$LANG}} LC_ALL='' LC_MESSAGES=C LANGUAGE='' TZ=UTC0 command tar "$@"
}
_owl_tar_says() { err=${1#*tar: }; err=${err//[\"\']/}; err=${err%"${err##*[! ]}"}; }    # a message from tar, without its name and without quotes
_owl_tar_lines() { # options... : a list from tar into nm, ty, lk, mt, md and ow. ended says how that went: ok, fail, usage, or part when there are too many
  local m own s d t rest n l; nm=() ty=() lk=() mt=() md=() ow=() says=() ended=part sum=1024 bad= fatal= up= denied= hidden=
  while read -r m own s d t rest; do
    case $m in
      =*) [[ $ended == usage ]] || { ended=fail; [[ $m == =0 ]] && ended=ok; }; break ;;
      [-dlhcbpCsDVM][-r][-w]*)
        [[ $m == V* ]] && continue
        (( ${#nm[@]} >= BASHOWL_LIMIT )) && break
        n=${rest#\"}; n=${n%\"}
        case $m in
          d*) if [[ $n == '"/' ]]; then n=; elif [[ $n == *\"/ ]]; then n=${n%\"/}/; fi ;;
          [lh]*) if [[ $m == l* ]]; then l=${n#*\" -> \"} n=${n%%\" -> \"*}; else l=${n#*\" link to \"} n=${n%%\" link to \"*}; fi
            [[ $l == *\\* ]] && printf -v l -- "${l//%/%%}"; lk[${#nm[@]}]=$l ;;
        esac
        [[ $n == *\\* ]] && printf -v n -- "${n//%/%%}"
        [[ $old == keep-newer ]] && { [[ $t == *.* ]] || t+=.; t+=000000000; mt[${#nm[@]}]="$d ${t:0:18}"; }
        [[ $remove && $s != *,* ]] && (( sum += (s + 511) / 512 * 512 + 512 + 512 * (${#n} > 90 ? 4 + ${#n} / 256 : 0) + head ))
        nm+=("$n") ty+=("${m:0:1}") md+=("${m:1:9}") ow+=("$own") ;;
      *) m="$m $own $s $d $t $rest"
        case $m in
          ' '*) ;;
          "Try "*--help*) ended=usage ;;
          *"Error is not recoverable"*) fatal=1 ;;
          *"Removing leading "*) [[ $m == *..* ]] && up=1 ;;
          *"Exiting with failure"* | *"Record size ="* | *"lone zero block"* | *"Use --wildcards"* | *"time stamp"* | *"unknown extended header"* | *"Substituting "* | *"Treating date"* | \
            *"socket ignored"* | *"These options are positional"* | *"Terminating zero"*) ;;
          *"Pattern matching"*) says+=("without --wildcards, tar takes * and ? as they are") ;;
          *"has no effect"*) _owl_tar_says "$m"; says+=("$err after the last name, and tar reports an error") ;;
          *": Not found in archive"*) _owl_tar_says "${m%: Not found*}"; says+=("$err is not in ${f/#-/the archive}") ;;
          *": Cannot stat: No such file"* | *": Cannot open: No such file"*) _owl_tar_says "${m%: Cannot *}"
            if [[ $err == *[*?[]* ]]; then says+=("nothing matches $err"); else says+=("$err does not exist"); fi ;;
          *": Cannot "*": Permission denied"*) denied=1; _owl_tar_says "${m%: Cannot *}"
            if (( me == EUID )); then says+=("you may not read $err")
            elif (( me )); then hidden=1                                    # somebody else than root may not see it either
            elif [[ $m == *": Cannot stat: "* ]]; then                      # is it there at all? Only root will see, unless tar found it in a folder by itself
              for l in "${names[@]}"; do l=${l//[\"\']/}; [[ ${l%"${l##*[!/]}"} == "${err%"${err##*[!/]}"}" ]] && hidden=1; done
              l=.; [[ $err == */* ]] && l=${err%/*}/; [[ -r $l ]] || hidden=1
            fi ;;
          *": Permission denied"*) (( me != EUID )) && { _owl_tar_says "${m%: Permission denied*}"; why="you may not read $err"; }; _owl_tar_says "$m"; bad=1 says+=("tar reports: $err") ;;
          *) _owl_tar_says "$m"; bad=1 says+=("tar reports: $err") ;;
        esac ;;
    esac
  done < <(_owl_tar_ask "$@" 2>&1 <"${from:-/dev/null}"; printf '\n=%s\n' $?)
  err=
}
_owl_tar_out() { # file : tar writes all of it anew. Fails when it can't
  local p=$1 d=.
  if [[ -d $p ]]; then _owl_fails "$p is a folder, so tar cannot write to it"; return 1; fi
  [[ -L $p ]] && { p=$(realpath -m -- "$p"); p=${p#"$PWD"/}; }
  [[ $p == */* ]] && d=${p%/*} && d=${d:-/}
  if [[ -b $p ]]; then w=($(lsblk -dno SIZE,MODEL -- "$p" 2>/dev/null)); warn+=("writes over the disk $p (${w[*]:-size unknown})")
  elif [[ -c $p || -p $p ]]; then :
  elif [[ -e $p ]]; then _owl_may w "$p" || { _owl_fails "you may not change $p, so tar will stop"; return 1; }; over+=("$p")
  elif [[ ! -d $d ]]; then (( me != EUID )) && _owl_hidden "$d" && return 1; _owl_fails "there is no folder $d, so tar will stop"; return 1
  elif ! _owl_may wx "$d"; then _owl_fails "you may not put a file in $d, so tar will stop"; return 1
  else make+=("$p"); fi
}

_owl_tar_read() { # -t only reads. Whether it ends with an error matters only when more comes after it
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= q u=()
  args=("$f") last=unknown; [[ $sep == @('&&'|'||') ]] || return
  if [[ $f == - || -e $f && ! -f $f && ! -d $f ]]; then last=maybe; return; fi
  for q in "${pass[@]}"; do [[ $q == --directory=* ]] && last=maybe || u+=("$q"); done; [[ $last == maybe ]] && return
  _owl_tar_lines -tv --quoting-style=c --file="$f" --force-local ${zip:+"$zip"} "${u[@]}"; [[ $why ]] && return
  case $ended in ok) last=ok ;; part) ;; *) last=fail; note+=("${says[@]:0:2}") ;; esac
}

# ---- Packing: asks tar what it would pack, with /dev/null as the archive, where it reads no files and writes nothing ------

_owl_tar_pack() {
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= j p q c there=1 to=$f mark left= head
  args=("$f"); [[ $f == - ]] && args=()
  if [[ $job == c ]]; then
    [[ $named ]] || { _owl_fails "tar refuses to make an archive of nothing"; job=none; return; }
    if [[ $auto && $f != - ]]; then
      case ${f##*.} in
        gz | tgz | taz) prog=gzip ;; Z | taZ) prog=compress ;; bz2 | tbz | tbz2 | tz2) prog=bzip2 ;; lz) prog=lzip ;; lzma | tlz) prog=lzma ;; xz | txz) prog=xz ;; lzo) prog=lzop ;; zst | tzst) prog=zstd ;;
      esac
    fi
    [[ $verify && $zips ]] && { _owl_fails "tar stops with an error: -W does not work with a compressed archive"; job=none; return; }
    [[ $verify && $prog ]] && { why="-W with -a is not covered yet"; return; }
    if [[ $f == - ]]; then
      for (( j = 0; j < ${#redir[@]}; j += 2 )); do [[ ${redir[j]} == '>'* ]] && to=${redir[j+1]}; done
      if [[ $to == - && $sep != '|'* && ! $hup ]]; then    # nohup puts it in a file
        _owl_fails "tar does not write an archive to the screen; it needs -f and a name"; return; fi
      [[ $to != - ]] && _owl_expand "$to" && to=${reply[0]}; why=
    fi
  else
    [[ $label ]] && { why="-V when changing an archive is not covered yet"; return; }
    [[ $remove && $job == u ]] && { why="--remove-files with -u is not covered yet"; return; }
    _owl_tar_there; there=$?; (( there > 1 )) && return
  fi
  if [[ $job != c ]]; then
    _owl_tar_order; p=; for q in "${pass[@]}"; do [[ $q == --files-from=* && -r ${q#*=} ]] && p=$(<"${q#*=}"); done 2>/dev/null
    [[ "${names[*]}$p" == *[*?[\\]* ]] && { why="not every tar takes a name with * ? [ or \\ in it here"; return; }    # Fedora's looks for it in the archive
  fi
  [[ -e $f ]] || for p in "${names[@]}"; do [[ $(realpath -ms -- "$p") == "$(realpath -ms -- "$f")" ]] && { why="$f is also among the files it packs"; return; }; done
  head=0; for p in '-S' '-H[!gouv]*' --posix '--pax-option*' --acls --selinux '--xattrs*'; do _owl_tar_has "$p" && head=2048; done    # these make longer headers
  if [[ $named || $pass ]]; then                                            # without names it still looks at its options
    [[ $named ]] || pass+=(--files-from=/dev/null); _owl_tar_lines -cvv --full-time --quoting-style=c --file=/dev/null --force-local ${incr:+-G} "${pass[@]}"; [[ $why ]] && return
    if [[ $ended == usage ]]; then _owl_fails "tar stops with an error: ${says[0]#tar reports: }"; job=none; return; fi
    [[ $verify && $ended != ok ]] && { why="-W is not covered yet when something goes wrong: ${says[0]}"; return; }
    [[ $prog && $fatal ]] && { why="tar will stop halfway, and may have made $f by then or not: ${says[0]}"; return; }    # the program that packs opens it, at its own pace
    [[ $named && $fatal && $job != c ]] && { why="tar will stop halfway: ${says[0]}"; return; }
  fi
  [[ $named ]] || { nm=() says=() fatal= ended=ok; }
  if [[ $job == c && $f != - ]]; then
    if [[ $backup && ( -f $f || -L $f && ! $deref ) ]]; then     # -h looks behind a link
      q=.; [[ $f == */* ]] && q=${f%/*}/; _owl_may wx "$q" || { why="you may not change what is in ${q%/}"; return; }
      [[ -e $f ]] || { why="$f is a link that leads nowhere, and --backup of that is not covered yet"; return; }
      _owl_tar_aside "$f" || return; over+=("$f") swap[$f]=1
    else _owl_tar_out "$f" || {
      if [[ $prog && $remove ]]; then why="tar cannot write $f, and --remove-files may delete the files all the same"
      elif [[ $prog && ( $snap || $ask ) ]]; then why="$f: ${note[-1]}"; fi; return; }
    fi
  elif [[ $job != c ]] && (( there )); then _owl_tar_out "$f" || return       # makes a new one
  elif [[ $job != c && $denied ]] && (( me != EUID && ! ${#nm[@]} )); then why="you may not read what tar would add"; return
  elif [[ $job != c ]] && (( ${#nm[@]} )); then chg+=("$f"); what='the end of'; [[ $job == u ]] && note+=("-u adds only files that are newer than their copy in it"); fi
  if [[ $snap ]]; then
    [[ $late || $moves -gt 1 ]] && { why="-g with a -C between the names is not covered yet"; return; }
    [[ -f $snap && -s $snap && "$(head -c 8 -- "$snap" | tr -d '\0')" != 'GNU tar-' ]] && { why="$snap is not a list that tar made for -g"; return; }
    _owl_tar_out "$snap" || { [[ $why ]] || why="tar cannot write $snap"; return; }
  fi
  note+=("${says[@]:0:2}")
  [[ $left ]] && note+=("$left has no effect after the last name, and tar reports an error")
  case $ended in fail) last=fail; [[ $denied && ! $says ]] && (( me != EUID )) && last=unknown && [[ $hidden ]] && last=maybe ;; part) last=unknown ;; esac; [[ $left ]] && last=fail
  if [[ $prog && $ask ]] && ! type -P -- "${prog%% *}" >/dev/null; then why="${prog%% *} is not installed, so tar will stop"; return; fi
  if [[ $prog && ! $fatal ]] && ! type -P -- "${prog%% *}" >/dev/null; then
    note+=("${prog%% *} is not installed, so tar will stop"); last=fail; [[ $remove ]] && why="--remove-files without ${prog%% *} is not covered yet"; return
  fi
  c=$named; if [[ ! $c || $c == . ]]; then c=; else c=${c%/}/; fi
  mark=.; [[ $to == */* ]] && mark=${to%/*}/
  if (( me && me != EUID )); then                                           # tar looked with your eyes, and somebody else may not get that far
    for p in "${names[@]}"; do for q in "${homes[@]:-.}"; do
      [[ $p == /* ]] && q=; q=${q:+${q%/}/}$p; while [[ $q == ?*/ ]]; do q=${q%/}; done; [[ -e $q || -L $q ]] || continue
      q=${q%/*}; q=${q:-/}; _owl_may x "$q" || { why=${why:-you may not look inside $q}; return; }
    done; done
  fi
  for (( j = 0; j < ${#nm[@]}; j++ )); do
    p=${nm[j]}; [[ $p == /* ]] || p=$c$p
    case ${ty[j]} in
      [-h]) if [[ $many && $last != fail ]]; then                  # which name belongs to which folder isn't followed
          for q in "${homes[@]}"; do [[ ${nm[j]} == /* ]] && q= || q=${q%/}/; [[ -e $q${nm[j]} ]] && ! _owl_may r "$q${nm[j]}" && last=maybe; done
        fi
        if [[ -e $p ]] && ! _owl_may r "$p"; then
          [[ $job == u ]] && { why="you may not read $p, and only tar knows if it has to"; return; }
          md[j]=; if [[ $many ]]; then last=maybe; else note+=("you may not read $p, so it will be missing"); _owl_tar_has --ignore-failed-read || last=fail; fi
        elif [[ $to != - && $p -ef $to ]]; then
          [[ $back ]] && { why="$to is also among the files it packs"; return; }; [[ $prog && $last != fail ]] && last=maybe
        fi ;;
      l) [[ $back && $(realpath -ms -- "$p") == "$(realpath -ms -- "$to")" ]] && { why="$to is also among the files it packs"; return; } ;;
      d) if (( me && me != EUID )); then for q in "${homes[@]:-.}"; do
          [[ ${nm[j]} == /* ]] && q= || q=${q%/}/; [[ -d $q${nm[j]} ]] && ! _owl_may rx "$q${nm[j]}" || continue
          [[ $why ]] && return; q+=${nm[j]}; [[ $remove || $job != c && ! $there == 1 ]] && { why="you may not look inside ${q%/}"; return; }
          [[ $last == fail ]] || last=maybe
        done; fi
        [[ $prog || $index ]] && [[ $last != fail && $to != - && $p -ef $mark ]] && last=maybe ;;     # it may see its own archive grow, and call that an error
    esac
  done
  [[ ( $index || $verify ) && $last != fail ]] && last=maybe                # -W compares afterwards, and may find a difference
  [[ $index && $says && ! -e $index ]] && { why="tar makes its list of names $index before it looks for the others"; return; }
  [[ $remove ]] && { _owl_tar_remove; [[ $why ]] && return; }
  [[ $ask && ( ${#nm[@]} -gt 0 || $says$denied && ! $fatal ) ]] && note=("${note[@]:0:n[6]}" "it will ask about each file first" "${note[@]:n[6]}")
}
_owl_tar_order() { # -r and -u read all options before the first name, and -c takes each one only for the names after it
  local p first=() rest=() tail=()
  for p in "${pass[@]}"; do
    case $p in
      --add-file=* | --files-from=*) rest+=("${tail[@]}" "$p"); tail=() left= ;;
      --directory=*) tail+=("$p"); left=-C ;;
      --exclude* | --*anchored | --*ignore-case | --*wildcards* | --recursion | --no-recursion) first+=("$p"); left=${p%%=*} ;;
      --null | --no-null | --*unquote | --*verbatim-files-from) tail+=("$p"); left=$p ;;
      -o) ;;                                                                 # means --old-archive only with -c
      *) rest+=("$p") ;;
    esac
  done
  pass=("${first[@]}" "${rest[@]}"); left=${left/#--exclude-from/-X}; [[ $job == u ]] || left=
}
_owl_tar_there() { # may it change the archive f? 0: yes, 1: there is none, so it makes one, 2: no
  local x
  if [[ -d $f ]]; then _owl_fails "$f is a folder, not an archive"; return 2; fi
  [[ -e $f ]] || return 1
  [[ -f $f ]] || { why="$f is not a plain file"; return 2; }
  _owl_may rw "$f" || { _owl_fails "you may not change $f, so tar will stop"; return 2; }
  [[ -r $f ]] || { why="you may not read $f, so I cannot look inside"; return 2; }
  [[ -s $f ]] || return 0
  x=$(od -An -tx1 -j257 -N5 -- "$f"); [[ $x == ' 75 73 74 61 72' ]] && return
  x=$(od -An -tx1 -N6 -- "$f"); x=${x// /}
  case $x in 1f8b* | 1f9d* | 425a68* | fd377a585a00 | 28b52ffd* | 4c5a4950* | 5d0000* | 894c5a4f*) _owl_fails "$f is compressed, and tar cannot change such an archive"; return 2 ;; esac
  why="$f does not look like an archive"; return 2
}
_owl_tar_aside() { # file : it gets another name before a new one takes its place. b becomes that name
  local x d=. y=0 z e; b=$1$suffix; [[ $1 == */* ]] && d=${1%/*}/
  if [[ $backup != simple ]]; then
    [[ $job == x && "/${nm[*]}" == *.~[0-9]*~* ]] && { why="the archive has backups with numbers in it too, and what --backup does then is not covered yet"; return 1; }
    [[ ! -d $d ]] || _owl_listed "$d" || return
    while IFS= read -r -d '' x; do
      [[ $x == "${1##*/}".~+([0-9])~ ]] || continue
      z=${x%\~} z=${z##*\~}; (( 10#$z > y )) && y=$(( 10#$z ))
    done < <(find "$d" -mindepth 1 -maxdepth 1 -name '*~' -printf '%f\0' 2>/dev/null)
    [[ $backup == numbered || $y -gt 0 ]] && b=$1.~$(( y + 1 ))~
  fi
  [[ -d $b ]] && { why="$b is a folder"; return 1; }
  [[ $back ]] || note+=("the old one stays as $b"); back=1
  [[ $job == x ]] && return
  if [[ -e $b || -L $b ]]; then over+=("$b") swap[$b]=1; else make+=("$b"); fi
}
_owl_tar_remove() { # --remove-files : what it packed goes away, and folders too when nothing is left in them
  local -A taken=() stay=(); local j p q x folders=() files=() left= real=()
  [[ $denied ]] && (( me != EUID )) && { why="you may not read all that tar would delete"; return; }
  [[ $many ]] && { why="--remove-files from more than one folder is not covered yet"; return; }
  [[ $incr ]] && for p in "${names[@]}"; do [[ $p == /* ]] || p=$c$p; [[ -d $p && ! -L $p ]] && { why="-g and --remove-files with a folder are not covered yet"; return; }; done    # with -V and --wildcards, tar does not even list it
  [[ $deref || $fatal || $ask || $ended == part && $prog ]] && { why="--remove-files is not covered yet here"; return; }
  [[ $ended == part ]] && more=1
  for (( j = 0; j < ${#nm[@]}; j++ )); do
    p=${nm[j]}; [[ $p == /* ]] || p=$c$p
    while [[ $p == *//* ]]; do p=${p//\/\//\/}; done; while [[ $p == ./?* ]]; do p=${p#./}; done; while [[ $p == */./* ]]; do p=${p//\/.\//\/}; done; p=${p%/} p=${p#"$PWD"/}
    [[ /$p/ == */@(.|..)/* || ! $p ]] && { why="--remove-files with . or .. in a name is not covered yet"; return; }
    real[j]=$p; if [[ -e $p && ! -L $p && $p -ef $to ]]; then [[ $prog ]] && { why="$to is also among the files it packs"; return; }; continue; fi
    [[ ${taken[$p]} && ${ty[j]} == d ]] && { why="--remove-files with the same folder twice is not covered yet"; return; }
    [[ ${taken[$p]} && $last != fail ]] && last=maybe                      # once it is big enough, tar has deleted it before it gets there again, and calls that an error
    [[ ${md[j]} && ! ${taken[$p]} ]] || continue
    taken[$p]=1 x=.; [[ $p == */* ]] && x=${p%/*} && x=${x:-/}
    _owl_may wx "$x" || { why="you may not change what is in $x"; return; }
    while [[ $x == ?*/* && ! -L $x ]]; do x=${x%/*}; done; [[ -L $x ]] && { why="--remove-files through the link $x is not covered yet"; return; }
    if [[ ${ty[j]} == d ]]; then folders+=("$p") kind[$p]=d; else files+=("$p"); fi
  done
  if (( ${#folders[@]} )); then
    [[ $incr ]] && { why="-g and --remove-files with a folder are not covered yet"; return; }    # from a list of names
    for p in "${folders[@]}"; do
      _owl_listed "$p" || return
      [[ $p -ef $mark ]] || continue
      [[ $prog ]] && { why="the new archive would be in $p, which --remove-files deletes"; return; }
      [[ -e $to ]] || stay[$p]=1 left=$p
    done
    while IFS= read -r -d '' x; do
      x=${x#./}; [[ ${taken[$x]} ]] && continue
      left=${left:-${x%/*}}; while [[ $x == ?*/* ]]; do x=${x%/*}; stay[$x]=1; done
    done < <(find "${folders[@]/#-/./-}" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
    for p in "${!stay[@]}"; do x=$p; while [[ $x == ?*/* ]]; do x=${x%/*}; stay[$x]=1; done; done
    [[ $job == c ]] && ! _owl_tar_has '-b*' && ! _owl_tar_has '--record-size*' || sum=10240    # else it may write out a part sooner
    q=; (( ${#stay[@]} )) && for p in "${real[@]}"; do                                          # tar deletes while it writes. After a folder it can't delete, it sometimes forgets others
      [[ $q && $sum -ge 10240 && $p != "$q"/* ]] && { why="$q is not empty by then, and tar may forget to delete some of what comes after it"; return; }
      [[ ${stay[$p]} ]] && q=$p
    done
    for p in "${folders[@]}"; do [[ ${stay[$p]} ]] || files+=("$p"); done
    [[ $left ]] && _owl_fails "$left is not empty by then, so tar leaves it and reports an error"
  fi
  _owl_once "${files[@]}" && del+=("${reply[@]}"); args+=("${files[@]}")
}
_owl_tar_change() { # -A and --delete
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= there p good=0 u=()
  args=("$f")
  [[ $moves != 0 || $picky || $label ]] && { why="${picky:-$([[ $label ]] && echo -V || echo -C)} with$jobs is not covered yet"; return; }
  if [[ $f == - ]]; then
    args=(); [[ $stdin ]] || { _owl_fails "tar needs -f and the name of an archive"; return; }
    last=maybe; return
  fi
  _owl_tar_there; there=$?; (( there > 1 )) && return; [[ $verify ]] && last=maybe    # -W compares with the files there are now
  if [[ $job == A ]]; then                                                  # do its options go together?
    u=(); for p in "${pass[@]}"; do [[ $p == @(-o|--add-file=*) ]] || u+=("$p"); done
    if (( ${#u[@]} )); then
      _owl_tar_lines -cvv --file=/dev/null --files-from=/dev/null "${u[@]}"; [[ $why ]] && return
      [[ $ended == usage ]] && { _owl_fails "tar stops with an error: ${says[0]#tar reports: }"; job=none; return; }
    fi
  fi
  (( there )) && { _owl_tar_out "$f" || return; }
  if [[ $job == A ]]; then
    for p in "${names[@]}"; do
      if [[ -d $p ]]; then why="$p is a folder, not an archive"; return
      elif [[ ! -e $p ]]; then _owl_missing "$p"
      elif ! _owl_may r "$p"; then _owl_fails "you may not read $p"
      elif [[ $p -ef $f ]]; then why="adding an archive to itself is not covered yet"; return
      elif [[ $(od -An -tx1 -j257 -N5 -- "$p" 2>/dev/null) != ' 75 73 74 61 72' ]]; then why="$p is not a plain archive, and tar may add rubbish or nothing"; return
      else good=1; fi
    done
    (( good && ! there )) && { chg+=("$f"); what='the end of'; }
    [[ $ask && $names ]] && note=("${note[@]:0:n[6]}" "it will ask about each archive first" "${note[@]:n[6]}")
  elif (( there )); then last=fail
  elif (( ${#names[@]} )); then
    _owl_tar_lines -tv --full-time --quoting-style=c --file="$f" --force-local "${pass[@]}"; [[ $why ]] && return
    [[ $up || $bad || $ended == usage ]] && { why="tar reports a problem with $f: ${says[0]#tar reports: }"; return; }
    note+=("${says[@]:0:2}"); [[ $ended == ok ]] || last=fail; (( ${#nm[@]} )) || return
    [[ $ended == part ]] && last=unknown
    chg+=("$f") what='what is in'; p=${nm[*]:0:4}; (( ${#nm[@]} > 4 )) && p+=" and $(( ${#nm[@]} - 4 )) more"; note+=("takes out of it: $p")
  fi
}

# ---- Unpacking: asks tar for the list, and follows in order what it would do with each name ------------------------------

_owl_tar_unpack() {
  local nm ty lk mt md ow says ended sum bad fatal up denied hidden from= c real= root_=$root j q P T left= saw= mask umask_= shut=() u=() b d was= list=()
  local -A at=() new=() gone=() had=() fresh=() kids=() when=() masks=() wrote=()
  (( me )) || root_=1; needs=folder args=("$f")
  [[ $out && $out != 1 ]] && { why=$out; return; }
  [[ $many ]] && { why="unpacking into more than one folder at once is not covered yet"; return; }
  dir=${named:-$dir}
  if [[ $f == - ]]; then
    [[ $stdin ]] || { _owl_fails "tar needs -f and the name of an archive"; return; }
    _owl_expand "$stdin" || return; from=${reply[0]} args=("$from")
    [[ -f $from ]] || { [[ $out ]] || why="the archive comes from somewhere else, so what is in it is only known once it runs"; last=unknown; return; }
  elif [[ -d $f ]]; then _owl_fails "$f is a folder, not an archive"; return
  elif [[ ! -e $f ]]; then _owl_missing "$f"; return
  elif [[ ! -f $f ]]; then why="$f is not a plain file, so what is in it is only known once it runs"; return; fi
  [[ -r ${from:-$f} ]] && _owl_may r "${from:-$f}" || { if _owl_may r "${from:-$f}"; then why="you may not read ${from:-$f}, so I cannot look inside"; else _owl_fails "you may not read ${from:-$f}"; fi; return; }
  for q in "${pass[@]}"; do
    [[ $q == --directory=* ]] || u+=("$q"); done                            # where it goes doesn't change what is in the list
  list=(-tv --full-time --quoting-style=c --show-transformed-names --file="$f" --force-local ${zip:+"$zip"} "${u[@]}"); u=()
  _owl_tar_lines "${list[@]}"; [[ $why ]] && return
  if (( ! ${#nm[@]} )) && [[ $ended != ok ]]; then
    note+=("${says[@]:0:2}"); (( ${#says[@]} )) || note+=("tar stops with an error"); last=fail; return
  fi
  [[ $up ]] && { why="the archive has unusual paths in it"; return; }
  [[ $bad ]] && { why="${f/#-/the archive} may be damaged: ${says[0]#tar reports: }"; return; }
  note+=("${says[@]:0:2}"); case $ended in fail) last=fail ;; part) more=1 last=unknown ;; esac
  if [[ $out ]] || (( ! ${#nm[@]} )); then { [[ -d $dir ]] && _owl_may x "$dir" || [[ $last == fail ]]; } || last=maybe; return; fi    # only some tars then look for the folder
  [[ -d $dir ]] || { (( me != EUID )) && _owl_hidden "$dir" && return; _owl_fails "there is no folder $dir, so tar will stop"; return; }
  [[ -x $dir ]] && _owl_may x "$dir" || { why="you may not look inside $dir"; return; }
  if [[ $dir == . ]]; then c=; else c=${dir%/}/; fi
  at=([/]=$c [//]=/); [[ $root_ && $perm != 0 ]] || { _owl_umask || return; umask_=$mask; }
  if [[ $old == keep-newer ]]; then
    for q in "${nm[@]}"; do [[ -e $c$q || -L $c$q ]] && u+=("$c$q"); done
    j=0; (( ${#u[@]} )) && while read -r q; do when[${u[j++]}]=${q:0:29}; done < <(TZ=UTC0 stat -c %y -- "${u[@]}" 2>/dev/null)
  fi
  q=; [[ ! $backup && ! $top && ! $old ]] && q=1
  for (( j = 0; j < ${#nm[@]}; j++ )); do
    b=${nm[j]}; d=${b%/*} P=${at[/$d]}                                      # most are plain files in the same folder as the one before. This is _owl_tar_put for those, and takes a third of the time
    if [[ $q && $d == "$was" && ${ty[j]} == - && $P && $P != '!' && ! $shut ]]; then
      b=$P${b##*/}
      if [[ $b != */ && $b != */.. && $b != */. && ! ${new[$b]+x} && ! ${gone[$b]} && ! -L $b && ! -d $b ]]; then
        if [[ ! ${fresh[/$P]} && -e $b ]]; then gone[$b]=1 had[$b]=f; else kids[/$P]=1; fi
        order+=("$b") new[$b]=f; continue
      fi
    fi
    _owl_tar_put "${nm[j]}" "${ty[j]}"; [[ $why ]] && return
    was=; [[ ${nm[j]} == */* && ${ty[j]} != d ]] && was=$d
  done
  for q in "${order[@]}"; do                                                # what was there before, and what is there now?
    T=${new[$q]}; [[ $T ]] || continue
    if [[ ! ${had[$q]} ]]; then if [[ ! ${gone[$q]} ]]; then make+=("$q"); [[ $T == d ]] && kind[$q]=d; elif [[ $T != d || ${kind[$q]} != d ]]; then over+=("$q") swap[$q]=1; fi
    elif [[ ${had[$q]} != d || $T != d ]]; then over+=("$q") swap[$q]=1; fi
  done
  over+=("${!wrote[@]}")
  for q in "${!gone[@]}"; do [[ ${new[$q]} ]] || del+=("$q"); done
  args+=("${make[@]:n[2]}" "${over[@]:n[1]}" "${del[@]:n[0]}")
  (( ${#masks[@]} )) && _owl_tar_folders
  w="${nm[*]}"; [[ $ask && ${w// } ]] && note=("${note[@]:0:n[6]}" "it will ask about each file first" "${note[@]:n[6]}")
}
_owl_tar_fail() { [[ $err ]] || note+=("$1"); err=1 last=fail; }              # one note is enough: tar goes on with the next name
_owl_tar_in() { # folder : P becomes its real place, with a / at the end. What is missing is made, as tar does. Fails when nothing can go there
  if [[ ${at[/$1]+x} ]]; then P=${at[/$1]}; [[ $P != '!' ]]; return; fi
  local q b=${1##*/} d=; [[ $1 == */* ]] && d=${1%/*} && d=${d:-/}
  _owl_tar_in "$d" || { at[/$1]='!'; return 1; }
  b=$P$b; _owl_tar_is "$b"
  case $T in
    d) ;;
    '') _owl_tar_make "$b" d ;;
    l) [[ ${new[$b]} ]] && { why="the archive makes the link $b and then puts files behind it"; return 1; }
      [[ -e $b ]] || { why="$b is a broken link"; return 1; }
      [[ -d $b ]] || { at[/$1]='!'; return 1; }
      [[ $real ]] || real=$(realpath -- "${c:-.}")                          # one name for each file, also behind a link
      q=$(readlink -- "$b"); d=${P#"$c"}; while [[ $q == ../* || $q == .. ]]; do [[ $d ]] || break; d=${d%/}; [[ $d == */* ]] && d=${d%/*}/ || d=; q=${q:3}; done
      if [[ /$q/ == *//?* || /$q/ == */../* || $(realpath -s -- "${real%/}/$d$q") != "$(realpath -- "$b")" ]]; then
        why="not every tar goes through the link $b"; return 1               # Ubuntu's refuses links that lead out of the folder it unpacks into
      fi
      b=$(realpath -- "$b")/; b=$c${b#"${real%/}"/}; at[/$1]=$b P=$b; return ;;
    *) at[/$1]='!'; return 1 ;;
  esac
  P=$b/ at[/$1]=$b/
}
_owl_tar_is() { # path in P : T says what is there by then: d, l, f, or nothing
  T=${new[$1]}; [[ $T || ${gone[$1]} || ${fresh[/$P]} ]] && return
  if [[ -L $1 ]]; then T=l; elif [[ -d $1 ]]; then T=d; elif [[ -e $1 ]]; then T=f; fi
}
_owl_tar_make() { [[ ${new[$1]+x} ]] || order+=("$1"); new[$1]=$2 kids[/$P]=1; [[ $2 == d ]] && fresh[/$1/]=1; }    # path type
_owl_tar_gone() { # path : what is there goes away
  if [[ ${new[$1]} ]]; then new[$1]=; else gone[$1]=1 had[$1]=$T; fi
  [[ $T == [dl] ]] && at=([/]=$c [//]=/); return 0
}
_owl_tar_bare() { # folder : is it empty by then?
  [[ ${kids[/$1/]} ]] && return 1; [[ ${fresh[/$1/]} ]] && return; _owl_listed "$1" || return
  local x; while IFS= read -r -d '' x; do [[ ${gone[$1/$x]} ]] || return 1; done < <(find "${1/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
}
_owl_tar_empty() { # folder : --recursive-unlink deletes all that is in it
  local x; _owl_under "${1%/}/"; (( more )) && { why="there are too many files in $1 to follow"; return 1; }
  [[ $root_ ]] || for x in "${found[@]}"; do
    [[ ${kind[$x]} == d ]] && ! _owl_may rwx "$x" && { _owl_may r "$x" && _owl_empty "$x" || { x=${x%/}; why="you may not change what is in ${x#./}"; return 1; }; }
  done
  for x in "${found[@]:1}"; do [[ $1 == ./* ]] || x=${x#./}; [[ ${new[$x]} ]] || gone[$x]=1; done
}
_owl_tar_put() { # name type : one name from the list. j is its number
  local n=$1 t=$2 d= q m was src clears='not every tar does the same here: with --recursive-unlink, some first delete all that is in'
  if [[ $top ]]; then                                                       # everything goes into that folder, except what is in one of the same name
    q=$n; while [[ $q == [./]* ]]; do q=${q:1}; done
    [[ ! $q && $delay ]] && { why="not every tar does the same with --one-top-level and --delay-directory-restore"; return; }
    [[ ! $q && $last != fail && $old == @(keep-newer|unlink) ]] && last=maybe    # not every tar calls this an error
    if [[ $q/ == "$top"/* ]]; then :; elif [[ $q ]]; then n=$top/$n; else n=$top; [[ $unlink ]] && { why="$clears $c$top"; return; }; [[ $t == [dD] ]] || { why="--one-top-level leaves no name for a file in the archive"; return; }; fi
  fi
  [[ $n ]] || return 0                                                      # --strip-components left nothing of it
  if [[ /$n/ == */./* || $n == *//* ]]; then
    while [[ $n == *//* ]]; do n=${n//\/\//\/}; done; while [[ $n == */./* ]]; do n=${n/\/.\//\/}; done; while [[ $n == ./* ]]; do n=${n#./}; done; n=${n%/.}; [[ $n == . ]] && n=
  fi
  case $t in C | s) t=- ;; D) t=d ;; M) why="the archive is one of several parts"; return ;; esac
  [[ $n == ?*/ ]] && { n=${n%/}; [[ $t == - ]] && t=d; }
  [[ /$n/ == */../* || $n == / ]] && { why="the archive has unusual paths in it"; return; }
  if [[ ! $root_ ]]; then                                                   # a folder its owner may not write to closes as soon as tar has left it
    for q in "${shut[@]}"; do
      if [[ $n/ != "$q"/* ]]; then left+="|$q|"; elif [[ $left == *"|$q|"* ]]; then why="tar closes $q before $n gets there"; return; fi
    done
    [[ $t == d && ${md[j]} != ?w[xs]* ]] && { [[ $n ]] || { why="the archive closes the folder it goes into"; return; }; shut+=("$n"); }
  fi
  if [[ ! $n ]]; then                                                       # the folder it unpacks into
    if [[ $unlink ]]; then why="$clears ${c:-this folder}"
    elif [[ $old == @(keep-newer|unlink) ]]; then last=maybe                # not every tar calls this an error
      [[ $old == unlink && ! $nodirs ]] && masks[${c:-.}]=$j
    elif [[ $old != @(keep|skip|unlink) ]]; then _owl_tar_mask "${c:-.}"; fi
    return
  fi
  [[ $n == */* ]] && d=${n%/*} && d=${d:-/}
  _owl_tar_in "$d" || { [[ $why ]] || _owl_tar_fail "$c$d is not a folder, so nothing can go into it"; return; }
  q=$P${n##*/} was=$P; _owl_tar_is "$q"
  if [[ $backup && $T == [lf] ]]; then
    [[ $t == h || $back && $backup != simple && ${had[$q]} ]] && { why="--backup with a second name for a file is not covered yet"; return; }
    [[ $T == l && $deref ]] && { why="-h with the link $q in the way is not covered yet"; return; }
    _owl_tar_aside "$q" || return
    _owl_tar_gone "$q"; _owl_tar_is "$b"; [[ $T ]] && _owl_tar_gone "$b"; _owl_tar_make "$b" f; T=
  fi
  if [[ $T && $old == unlink ]]; then                                       # -U and --recursive-unlink delete first
    if [[ $T == d ]]; then
      m=${P%/}; m=${m:-${P:+/}}; m=${m:-.}; [[ $root_ || ${fresh[/$P]} ]] || _owl_may w "$m" || { why="you may not change what is in $m"; return; }
      if [[ ! $unlink ]]; then _owl_tar_bare "$q" || { _owl_tar_fail "$q is not empty, so tar cannot delete it first and reports an error"; return; }
      else [[ ${fresh[/$q/]} ]] || _owl_tar_empty "$q" || return; fi
      for m in "${!new[@]}"; do [[ $m == "$q"/* ]] && new[$m]=; done; unset -v 'kids[/$q/]'
      [[ $t == d && ! ${new[$q]} ]] && masks[$q]=$j                         # an empty one comes back with the permissions from the archive
    fi
    _owl_tar_gone "$q"; T=
  elif [[ $T == [lf] && $old == keep-newer ]]; then
    m=${when[$q]}; [[ $m ]] || { m=$(TZ=UTC0 stat -c %y -- "$q"); m=${m:0:29}; }
    [[ ${mt[j]} > $m ]] || { [[ $saw ]] || note+=("$q is as new or newer, so tar leaves it alone"); saw=1; return; }
  fi
  if [[ $t == d ]]; then
    case $T in
      '') _owl_tar_make "$q" d ;;
      d) if [[ $old == keep-newer ]]; then _owl_tar_bare "$q" || last=maybe       # tar 1.35 calls this an error
        elif [[ $old != @(keep|skip) && ! ${fresh[/$q/]} ]]; then _owl_tar_mask "$q"; [[ $why ]] && return; fi ;;
      *) [[ $old == @(keep|skip) || $T == l && $keep && -d $q ]] && return
        if [[ $T == l && -d $q && ! ${new[$q]} ]]; then
          [[ $deref ]] && { why="-h with the link $q in the way is not covered yet"; return; }
          note+=("$q is a link to a folder, and tar puts a real folder in its place")
        fi
        _owl_tar_gone "$q"; _owl_tar_make "$q" d ;;
    esac
    return
  fi
  if [[ $t == h ]]; then                                                    # a second name for a file that must be there already
    [[ $top ]] && { why="with --one-top-level, tar does not treat second names for a file the same on every system"; return; }
    src=${lk[j]}; while [[ $src == ./* ]]; do src=${src#./}; done; m=$T T=
    [[ /$src/ == */../* ]] && { why="the archive has unusual paths in it"; return; }
    d=; [[ $src == */* ]] && d=${src%/*} && d=${d:-/}
    if [[ ${at[/$d]+x} || -d $c$d ]] && _owl_tar_in "$d"; then src=$P${src##*/}; _owl_tar_is "$src"; fi
    [[ $why ]] && return; P=$was
    [[ $T ]] || { _owl_tar_fail "$n is a second name for $src, which is not there, so tar reports an error"; return; }
    [[ $T == d ]] && { why="$src is a folder"; return; }
    [[ $src == "$q" ]] && return
    [[ $m && ! ${new[$q]} && ! ${new[$src]} && $q -ef $src && ! -L $q && ! -L $src ]] && return
    [[ ${when[$src]} ]] && mt[j]=${when[$src]}; T=$m
  elif [[ $t == [cb] && ! $root_ ]]; then
    [[ $T ]] && why="a device is in the way of $q"; _owl_tar_fail "only root may make the device $q"; return
  fi
  if [[ $T ]]; then
    case $old in
      keep) _owl_tar_fail "$q exists, so tar leaves it alone and reports an error"; return ;;
      skip) [[ $saw ]] || note+=("$q exists, so tar leaves it alone"); saw=1; return ;;
    esac
    if [[ $T == d ]]; then
      if [[ $old == overwrite && $t == - ]] || ! _owl_tar_bare "$q"; then _owl_tar_fail "$q is a folder, so tar cannot put a file there"; return; fi
      for m in "${!new[@]}"; do [[ $m == "$q"/* ]] && new[$m]=; done
    elif [[ $old == overwrite && $t == - ]]; then
      [[ $T == l && $deref ]] && { why="-h with the link $q in the way is not covered yet"; return; }
      if [[ $T == f && ! ${new[$q]} && -f $q ]]; then                        # writes into the file instead of replacing it
        [[ $q -ef ${from:-$f} ]] && { why="tar would write over the archive while it reads it"; return; }
        _owl_may w "$q" || { why="you may not change $q"; return; }
        wrote[$q]=1; return
      fi
    fi
    _owl_tar_gone "$q"; unset -v 'wrote[$q]'
  fi
  if [[ $t == l ]]; then _owl_tar_make "$q" l; else _owl_tar_make "$q" f; fi
  if [[ $touch && $t != l ]]; then when[$q]=9; else when[$q]=${mt[j]}; fi
}
_owl_tar_mask() { # folder : it was there already, and tar sets its permissions anew
  [[ $nodirs ]] || { masks[$1]=$j; return; }
  [[ $perm == 1 || $root_ && $perm != 0 ]] && return
  local m=$(( 8#$(stat -L -c %a -- "$1") ))
  (( m & (07000 | umask_) )) && why="not every tar leaves the permissions of ${1%/} alone with --no-overwrite-dir"
}
_owl_tar_folders() { # it also sets the permissions of folders that were there already, and as root their owner
  local q d groups= i=0 m o got own want full= owned= k=("${!masks[@]}") hit=() b=() who=() foreign= id _; local -A us=() gs=()
  if [[ $root_ && $owner != 0 ]] && ! _owl_tar_has --numeric-owner; then   # the archive names people. Where one isn't known here, tar takes the number
    while IFS=: read -r o _ id _; do us[/$o]=$id; done </etc/passwd; while IFS=: read -r o _ id _; do gs[/$o]=$id; done </etc/group
    for q in "${k[@]}"; do
      o=${ow[masks[$q]]}; [[ ${us[/${o%%/*}]} && ${gs[/${o#*/}]} || $b ]] && continue
      while read -r m id; do
        [[ $m == @(passwd|group): && "$id " != *([[:space:]]|files|systemd|compat)?(\#*) ]] && { why="$o may be known elsewhere, and bashowl looks only in /etc"; return; }
      done 2>/dev/null </etc/nsswitch.conf                                  # asking further could need the network
      b=("${ow[@]}"); _owl_tar_lines "${list[@]}" --numeric-owner; [[ ${#ow[@]} == "${#b[@]}" ]] || { why="the archive changed just now"; return; }
    done
    for q in "${k[@]}"; do
      i=${masks[$q]} o=${b[masks[$q]]-${ow[masks[$q]]}} id=${ow[masks[$q]]}
      own=${us[/${o%%/*}]:-${id%%/*}}; who[i]=$own/${gs[/${o#*/}]:-${id#*/}}
    done; i=0
    for q in "${!who[@]}"; do ow[q]=${who[q]}; done
  fi
  [[ $perm == 1 || $root_ && $perm != 0 ]] && full=1
  while read -r got own; do
    q=${k[i++]} m=${md[masks[$q]]} want=0
    for (( o = 0; o < 9; o++ )); do [[ ${m:o:1} == [rwxst] ]] && (( want |= 256 >> o )); done
    if [[ $full ]]; then
      [[ ${m:2:1} == [sS] ]] && (( want |= 2048 )); [[ ${m:5:1} == [sS] ]] && (( want |= 1024 )); [[ ${m:8:1} == [tT] ]] && (( want |= 512 ))
    else (( want = want & ~umask_ | 8#$got & ~511 )); fi
    o=; if [[ $old == unlink && $q != "${c:-.}" && ! ( $root_ && $owner != 0 ) ]]; then     # tar made it anew, so it belongs to whoever runs tar
      d=.; [[ ${q%/} == */* ]] && d=${q%/*}/; m=0; (( me )) && { [[ $groups ]] || _owl_groups; m=${groups# }; m=${m%% *}; }; [[ -g $d ]] && m=$(stat -L -c %g -- "$d")
      [[ $own != "$me/$m" ]] && o=1 owned=1; own=
    elif [[ $root_ && $owner != 0 && $own != "${ow[masks[$q]]}" ]]; then o=1 owned=1; fi
    (( want != 8#$got )) || [[ $o ]] && { hit+=("${q%/}"); [[ $old == unlink && $q == "${c:-.}" ]] && { why="not every tar sets the permissions of ${c:-this folder} with -U"; return; }; }
    [[ $root_ || ! $own ]] || _owl_owns "$q" || foreign=$q
  done < <(stat -L -c '%a %u/%g' -- "${k[@]}" 2>/dev/null)
  if [[ $foreign ]]; then _owl_fails "${foreign%/} belongs to someone else, so tar reports an error when it sets its date"
  elif (( ${#hit[@]} )); then
    m="sets new permissions ${owned:+or owners }on ${#hit[@]} folder"; (( ${#hit[@]} > 1 )) && m+=s; note+=("$m already there: ${hit[*]:0:4}")
  fi
}
