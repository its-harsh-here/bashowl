# zip: packs files into an archive, or adds them to one. Asks the real zip with -sf which files it would take
# kind: 1
# options: -0, -9, -b old, -db, -dc, -dd, -dg, -ds 1m, -du, -dv, -D, -e, -fd, -fz, -fz-, -g, -j, -k, -l, -ll, -MM, -n .png, -nw, -p, -P x,
#     -q, -r, -RE, -s 0, -sb, -sc, -sd, -sf, -so, -sv, -t 2001-01-01, -tt 2099-01-01, -T, -u, -UN=warn, -v, -ws, -X, -X-, -y, -Z store, -O new,
#     -h, -h2, -L, -?, --quiet, --recurse-paths, --junk-paths, --symlinks, --update, --output-file=new, --help
# declined: -A, -c, -DF, -F, -FF, -FI, -FS, -J, -lf log, -o, -s 1m, -sp, -TT ./x.sh, -U, -z, -@
# folder: mkdir -p web/img old; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo '<p>' > web/index.html; echo png > web/img/logo.png; zip -q old.zip a.log; zip -q full.zip a.log b.log; cp full.zip two.zip; ln two.zip same.zip; echo 7 > secret; chmod 0 secret; echo no > no.zip; echo 1 > 'my file'
# examples:
#   $ zip new a.log b.log
#   creates 1 file: new.zip
#   $ zip -r web.zip web
#   creates 1 file: web.zip
#   $ zip old.zip b.log
#   changes what is in 1 file (170 B): old.zip
#   $ zip -u old a.log
#   zip has nothing to do here
#   $ zip -d full b.log
#   changes what is in 1 file (319 B): full.zip
#   takes out of it: b.log
#   $ zip -d full.zip nofile
#   nofile is not in full.zip
#   zip has nothing to do here
#   $ zip -rm web web
#   deletes 2 files and 2 folders (8 B): web/index.html  web/img/logo.png  web/img  web
#   creates 1 file: web.zip
#   the archive holds what was in the old files
#   $ zip -m new a.log "my file" nofile
#   deletes 2 files (12 B): a.log  my file
#   creates 1 file: new.zip
#   nofile does not exist
#   the archive holds what was in the old files
#   $ zip -rm new web -x "*.png"
#   deletes 1 file (4 B): web/index.html
#   creates 1 file: new.zip
#   the archive holds what was in the old files
#   $ zip full --out copy
#   creates 1 file: copy.zip
#   $ zip full.zip a.log -O old.zip
#   overwrites 1 file (170 B): old.zip
#   $ zip new nofile
#   nofile does not exist
#   zip has nothing to do here
#   $ zip no/x a.log
#   there is no folder no, so zip cannot write no/x.zip
#   $ zip no.zip a.log
#   zip stops with an error: Zip file structure invalid (no.zip)
#   $ zip -m new secret
#   no preview: you may not read secret, and zip then leaves some files where they are
#   $ zip -r - web > x.zip
#   creates 1 file: x.zip
#   $ cat a.log | zip new -
#   creates 1 file: new.zip
#   $ find . | zip new -@
#   no preview: zip reads names from its input here, and those are only known once it runs
#   $ zip -Y new a.log
#   zip stops with an error: it does not know -Y

# Every option of zip 3.0: its letters, its long name, and then r for a word that follows, l for several, and n when a dash after it means no
_owl_zip_all='0/store 1/compress-1 2/compress-2 3/compress-3 4/compress-4 5/compress-5 6/compress-6 7/compress-7 8/compress-8 9/compress-9 A/adjust-sfx b/temp-path/r
c/entry-comments d/delete db/display-bytes/n dc/display-counts/n dd/display-dots/n dg/display-globaldots/n ds/dot-size/r du/display-usize/n dv/display-volume/n D/no-dir-entries
DF/difference-archive e/encrypt F/fix FF/fixfix FI/fifo/n FS/filesync f/freshen fd/force-descriptors fz/force-zip64/n g/grow h/help H/help ?/help h2/more-help i/include/l j/junk-paths
J/junk-sfx k/DOS-names l/to-crlf ll/from-crlf lf/logfile-path/r la/log-append/n li/log-info/n L/license m/move mm/- MM/must-match n/suffixes/r nw/no-wild o/latest-time O/output-file/r
p/paths P/password/r q/quiet r/recurse-paths R/recurse-patterns RE/regex s/split-size/r sp/split-pause sv/split-verbose sb/split-bell sc/show-command sd/show-debug sf/show-files/n
so/show-options su/show-unicode/n sU/show-just-unicode/n t/from-date/r tt/before-date/r T/test TT/unzip-command/r u/update U/copy-entries UN/unicode/r v/verbose -/version
ws/wild-stop-dirs x/exclude/l X/strip-extra/n y/symlinks z/archive-comment Z/compression-method/r @/names-stdin'

_owl_zip() {
  _owl_load gzip && _owl_installed || return
  local w v o e i=0 all pass=() names=() plain= gone= del_= fresh= grow= deep= flat_= test_= out= show= ask= dated= temp= whole= pass_= short= f to nm=() total=0 action= says=() err= N=
  for w in ZIPOPT ZIP; do _owl_environment "$w" || return; [[ ${reply[0]} ]] && { why="zip also takes options from $w here"; return; }; done
  _owl_pack_all "$@" || return; all=("${reply[@]}"); args=()
  (( ${#all[@]} )) || { [[ $stdin ]] && last=unknown; return; }
  [[ ${#all[@]} -eq 1 && ${all[0]} == -v ]] && return
  while (( i < ${#all[@]} )); do                                            # zip takes options anywhere before a --
    w=${all[i++]}
    if [[ $plain || $w != -?* ]]; then names+=("$w"); continue; fi
    if [[ $w == -- ]]; then
      (( ${#names[@]} )) || { _owl_fails "zip stops with an error: -- cannot stand before the name of the archive"; return; }; plain=1; continue
    fi
    if [[ $w == --* ]]; then
      v=; [[ $w == *=* ]] && v==${w#*=}; w=${w%%=*}; N=; [[ $w == *- ]] && N=- w=${w%-}; e=
      for o in $_owl_zip_all; do o=${o#*/}; [[ ${o%%/*} == "${w#--}" ]] && { e=$o; break; }; [[ $o == "${w#--}"* && $e != "$o" ]] && e=${e:+!}$o; done
      [[ $e && $e != '!'* ]] || { _owl_fails "zip stops with an error: it does not know $w"; return; }
      _owl_zip_takes "${e%%/*}" "${e#*/}" || return
    else
      w=${w#-}
      while [[ $w ]]; do
        e= N=; for o in $_owl_zip_all; do [[ ${w:0:2} == "${o%%/*}" ]] && { e=$o; break; }; [[ ${w:0:1} == "${o%%/*}" ]] && e=$o; done
        [[ $e && $e != -* ]] || { _owl_fails "zip stops with an error: it does not know -${w:0:1}"; return; }
        v=${e%%/*} w=${w:${#v}} e=${e#*/}; v=
        [[ $w == -* ]] && N=- w=${w:1}
        if [[ $e == */[rl] ]]; then [[ $N ]] && w=-$w N=; [[ $w ]] && v==${w#=} w=; fi
        _owl_zip_takes "${e%%/*}" "${e#*/}" || return
      done
    fi
  done
  [[ $show == c ]] && { _owl_fails "zip only shows what it was given with -sc, and ends with an error"; return; }
  [[ $show && $gone ]] && { why="even with -sf, -m deletes the files that are the same in the archive"; return; }
  [[ $show ]] && { last=maybe; return; }
  (( ${#names[@]} )) || names=(-)
  f=${names[0]} names=("${names[@]:1}")
  if [[ $f == - ]]; then
    [[ $action$grow$whole ]] && { _owl_fails "zip stops with an error: it cannot do that with an archive that goes somewhere else"; return; }
    [[ $gone ]] && { why="-m with an archive that goes somewhere else is not covered yet"; return; }; [[ $out ]] && why="--out without an archive is not covered yet"
    [[ $why ]] && return; last=maybe; [[ $ask ]] && note+=("it will ask for a password first")
    if [[ $sep == @('&&'|'||') && $redir && ! $ask && ${#names[@]} -gt 0 && " ${names[*]} " != *" - "* ]]; then
      _owl_zip_list || return; note+=("${says[@]:0:2}")
      if (( total )); then last=ok; _owl_zip_read || return; else _owl_fails "zip has nothing to do here"; fi
    fi
    args=("${names[@]}"); return
  fi
  [[ $f ]] || { why="an empty name for the archive is not covered yet"; return; }
  [[ ${f##*/} == *.* ]] || f+=.zip
  to=${out:-$f}; [[ ${to##*/} == *.* ]] || to+=.zip
  (( me == EUID )) || [[ ! -e $f ]] || _owl_read "$f" || { why="you may not read $f, so I cannot look inside"; return; }
  _owl_zip_seen "$f" "$to" || return; [[ $del_ ]] || _owl_zip_seen "${names[@]}" || return
  if [[ ( $action == -f || $action == -u ) && ${#names[@]} -eq 0 && -e $f ]]; then
    [[ $flat_ || $short ]] && { why="$action with ${flat_:-$short} and no names is not covered yet"; return; }
    # then it looks for all the files it has already
    local kept=("${pass[@]}"); pass=(); _owl_zip_list || return; pass=("${kept[@]}")
    (( ${#nm[@]} == total && total <= 1500 )) || { why="there are too many files in $f"; return; }
    _owl_zip_seen "${nm[@]}" || return
    for w in "${nm[@]}"; do [[ $w == *[][*?\\]* ]] && { why="$f has unusual names in it"; return; }; [[ -e $w && ! -d $w ]] && names+=("$w"); done; nm=() total=0
    (( ${#names[@]} )) || { _owl_fails "zip has nothing to do here"; return; }
  fi
  args=("$f" "$to" "${names[@]}")
  if [[ $deep && $action$dated == -[uf-]* ]]; then                          # a > gives a file the time of now, and zip may meet it in a folder
    for (( i = 0; i < ${#redir[@]}; i += 2 )); do
      w=${redir[i+1]}; [[ ${redir[i]} == '>'* && $w != /dev/* ]] || continue
      _owl_expand "$w" || return; [[ -f ${reply[0]} ]] && { why="zip looks at the time of each file, and the > changes that of ${reply[0]}"; return; }
    done
  fi
  (( ${#names[@]} )) || [[ $out ]] || {
    if [[ $test_ ]]; then last=maybe; args=("$f"); else _owl_fails "zip has nothing to do here"; fi; return
  }
  [[ $action == *[uf]* && $gone ]] && { why="with -m, $action also deletes files that are the same in the archive, and that is not covered yet"; return; }
  [[ $gone && ( $dated || $flat_ ) ]] && { why="-m with ${flat_:-$dated} is not covered yet"; return; }
  [[ -L $to && ! -e $to ]] && { why="$to is a broken link"; return; }
  [[ $whole && ( $grow || $del_ ) ]] && { _owl_fails "zip stops with an error: -s does not go together with -d or -g"; return; }
  [[ $whole && ! $out && -e $f ]] && { _owl_fails "with -s, zip cannot change an archive that is there; it needs --out"; return; }
  [[ $test_ && $del_ ]] && { why="with -T, zip changes nothing when -d would leave the archive empty, and that is not covered yet"; return; }
  [[ $test_ && $pass_ ]] && { why="zip itself can crash when -T meets a password, and then it leaves a stray file"; return; }
  if (( ! ${#names[@]} )); then                                             # then --out only makes a copy
    gone=; [[ $dated ]] && { why="--out without names and with $dated is not covered yet"; return; }
  fi
  [[ $whole && $to != *.zip ]] && { why="-s with a name that doesn't end in .zip is not covered yet"; return; }
  _owl_zip_list || { [[ $ask && ! $why ]] && why="zip may ask for a password before it stops: ${note[-1]}"; return; }
  (( ${#says[@]} )) && note+=("${says[@]:0:2}")
  if (( ! total )); then
    [[ " ${pass[*]}" == *" --include="* && ! -e $f ]] && { why="no file fits -i, and zip may then make an empty archive"; return; }
    [[ $test_ && -e $f ]] && { last=maybe note+=("zip only tests $f here"); return; }
    [[ $deep ]] && (( me != EUID )) && { w=$(find -L "${names[@]/#-/./-}" -type d \( ! -readable -o ! -executable \) -print -quit 2>/dev/null); [[ $w ]] && { why="you may not look inside $w"; return; }; }
    [[ $ask ]] && { why="zip has nothing to do here, but it may ask for a password first"; return; }
    _owl_fails "zip has nothing to do here"; return
  fi
  [[ $ask && ( -d $to || $to == */* && ! -d ${to%/*}/ ) ]] && { why="zip cannot write $to, but it may ask for a password first"; return; }
  v=.; [[ $to == */* ]] && v=${to%/*} && v=${v:-/}
  if [[ -d $to ]]; then _owl_fails "$to is a folder, so zip cannot write to it"; return
  elif [[ ! -d $v ]]; then _owl_fails "there is no folder $v, so zip cannot write $to"; return
  elif [[ -e $to && ! -f $to ]]; then why="$to is not a plain file"; return
  elif [[ -e $to ]] && ! _owl_may w "$to"; then _owl_fails "you may not change $to, so zip will stop"; return
  elif ! _owl_may wx "$v"; then
    if [[ $temp || $grow ]]; then why="you may not change what is in $v"; else _owl_fails "you may not put a file in $v, so zip will stop"; fi; return
  fi
  [[ $temp ]] && ! { [[ -d $temp ]] && _owl_may wx "$temp"; } && { why="zip cannot use $temp for its temporary file"; return; }
  [[ $test_ ]] && ! type -P unzip >/dev/null && { why="-T needs unzip, which is not installed here"; return; }
  _owl_zip_read || return
  args=("$f" "$to" "${names[@]}")
  [[ -L $to ]] && { to=$(realpath -- "$to"); to=${to#"$PWD"/}; }
  if [[ ! -e $to ]]; then make+=("$to"); elif [[ $out ]]; then over+=("$to"); else chg+=("$to") what='what is in'; fi
  needs=checked; [[ -e $to ]] && ! _owl_may w "$to" && { why="you may not change $to"; return; }
  if [[ $del_ ]]; then printf -v w '  %s' "${nm[@]:0:5}"; note+=("takes out of it: ${w:2}$( (( total > 5 )) && echo "  and $(( total - 5 )) more")"); fi
  [[ $gone && ! $del_ ]] && { _owl_zip_gone || return; }
  swap[$to]=1
  [[ $ask ]] && note+=("it will ask for a password first")
  return 0
}
_owl_zip_takes() { # long-name kind : notes what an option means, and adds it to what the real zip may see. v has = and its value, w the rest of the letters
  local vals=() k=${2#"$1"}
  case $k in
    r) if [[ $v ]]; then vals=("${v#=}"); else (( i < ${#all[@]} )) || { _owl_fails "zip needs one more word after --$1"; return 1; }; vals=("${all[i++]}"); fi ;;
    l) if [[ $v ]]; then vals=("${v#=}"); else
        (( i < ${#all[@]} )) || { _owl_fails "zip needs one more word after --$1"; return 1; }; vals=("${all[i++]}")
        while (( i < ${#all[@]} )); do [[ ${all[i]} == @ ]] && { (( i++ )); break; }; [[ ${all[i]} == -* ]] && break; vals+=("${all[i++]}"); done
      fi ;;
    *) [[ $v ]] && { _owl_fails "zip stops with an error: --$1 takes no value"; return 1; }
      [[ $N && $k != n ]] && { _owl_fails "zip stops with an error: --$1 cannot have a dash after it"; return 1; } ;;
  esac
  case $1 in
    help | more-help | license | version) return 1 ;;                       # it prints that and stops, whatever comes next
    show-*) [[ $N ]] && { why="--$1- is not covered yet"; return 1; }; case $1 in show-debug) ;; show-command) show=c ;; *) show=${show:-1} ;; esac; return 0 ;;
    adjust-sfx | entry-comments | difference-archive | fix | fixfix | fifo | filesync | junk-sfx | logfile-path | latest-time | split-pause | unzip-command | copy-entries | archive-comment)
      if [[ $1 == filesync ]]; then why="--$1 may leave the archive as it is, and that is not covered yet"; else why="--$1 is not covered yet"; fi; return 1 ;;
    names-stdin) why="zip reads names from its input here, and those are only known once it runs"; return 1 ;;
    -) _owl_fails "zip stops with an error: it does not know -mm"; return 1 ;;
    split-size) [[ ${vals[0]} == @(0|-) ]] || { why="an archive in several parts is not covered yet"; return 1; }; whole=1; return 0 ;;
    delete | update | freshen) [[ $action ]] && { _owl_fails "zip stops with an error: it does only one of -d, -u, -f and -U"; return 1; }; action=-${1:0:1}; [[ $1 == delete ]] && del_=1 ;;
    move) gone=1; return ;;                                                  # never passed on: zip -sf -m really deletes files
    grow) grow=1 ;; junk-paths) flat_=-j ;; DOS-names) short=-k ;; test) test_=1; return ;; output-file) out=${vals[0]} ;; temp-path) temp=${vals[0]}; return 0 ;;
    encrypt) ask=1 pass_=1; return ;; password) pass_=1; [[ ${vals[0]} ]] || { _owl_fails "zip stops with an error: the password is empty"; return 1; }; return 0 ;;
    quiet | verbose | log-append | log-info | display-* | dot-size | split-*) [[ $1 == dot-size ]] && ! [[ ${vals[0]} =~ ^[0-9]{1,6}[kmg]?$ ]] && { why="--dot-size=${vals[0]} is not covered yet"; return 1; }; return 0 ;;
    from-date | before-date) dated=--$1 ;; recurse-paths | recurse-patterns) deep=1 ;;
  esac
  if (( ${#vals[@]} )); then for k in "${vals[@]}"; do pass+=("--$1=$k"); done; else pass+=("--$1$N"); fi
}
_owl_zip_seen() { # names... : with sudo, zip may find a file that you cannot see
  local p; (( me != EUID )) || return 0
  for p in "$@"; do [[ -e $p || -L $p ]] || ! _owl_hidden "$p" || return 1; done; return 0
}
_owl_zip_list() { # which files it would take, or take out, into nm. The real zip says so with -sf, and then stops
  local l code= head= e x=("$f"); [[ $f == -?* ]] && x=("./$f")
  (( ${#names[@]} )) && x+=(-- "${names[@]}")
  while IFS= read -r l; do
    case $l in
      '='*) code=${l#=} ;;
      *"zip warning: name not matched: "*) l=${l##*not matched: }
        [[ $del_ ]] || _owl_zip_seen "$l" || return
        if [[ $del_ ]]; then says+=("$l is not in $f"); elif [[ $l == *[*?[]* ]]; then says+=("nothing matches $l"); else says+=("$l does not exist"); fi ;;
      *"zip error: "*) err=${l##*zip error: } ;;
      "Would "*: | "Archive contains:") head=1 ;;
      "Total "*) total=${l#Total }; total=${total%% *} ;;
      '  '*) [[ $head ]] && nm+=("${l:2}") ;;
    esac
  done < <(timeout -s KILL .25 zip -sf "${pass[@]}" "${x[@]}" 2>&1 </dev/null; printf '\n=%s\n' "$?")
  [[ ! $del_ && "${names[*]}" == *[*?[]* ]] && for e in "${nm[@]}"; do      # a pattern for what is in the archive: a link there can be a folder here, and zip then warns
    [[ $e != */ && -L $e && -d $e ]] && { last=maybe; break; }
  done
  if [[ $code == 137 || $code == 124 ]]; then
    [[ $gone || $action || -e $f || " ${pass[*]}" == *" --"@(include|exclude|from-date|before-date)=* ]] && { why="there are too many files to look through"; return 1; }
    for e in "${names[@]}"; do [[ -e $e ]] && { total=1 nm=() last=maybe; return; }; done; why="there are too many files to look through"; return 1
  elif [[ $code != 0 ]]; then
    if [[ $err == *"Nothing to do"* ]]; then total=0; return; fi
    [[ $err == *"no read permission"* ]] && (( me != EUID )) && { why="you may not read a file that zip reads here"; return 1; }
    _owl_fails "zip stops with an error: ${err:-it ended with $code}"; return 1
  fi
}
_owl_zip_read() { # may it read all of them?
  local p i r shut=; (( ${#names[@]} > 1 )) && for p in "${names[@]}"; do [[ $p == */ && -L ${p%/} ]] && { why="$p is a link to a folder, and zip may take it for two things with one name"; return 1; }; done
  [[ $del_ || ! $deep && ${#names[@]} -eq 0 ]] && return
  for p in "${nm[@]:0:BASHOWL_LIMIT}"; do [[ -e $p || -L $p ]] || p=/$p; [[ -e $p && ! -L $p ]] || continue; _owl_read "$p" && continue; i=$?; shut=$p r=$i; (( i == 2 )) || break; done    # 2: they may and you may not
  [[ $shut ]] || return 0
  [[ $gone ]] && { why="you may not read $shut, and zip then leaves some files where they are"; return 1; }
  [[ $test_ ]] && { why="you may not read $shut, and with -T zip may then change nothing"; return 1; }
  (( r == 2 )) || _owl_fails "you may not read $shut, so zip leaves that out"; return 0
}
_owl_zip_gone() { # -m deletes the files it took, and then the folders that are empty. With -D it takes no folders, and leaves them
  local p q d= files=() dirs=() l=() abs=() x; local -A away=() tried=()
  (( ${#nm[@]} == total )) || { why="the list of files could not be read"; return 1; }
  (( total <= BASHOWL_LIMIT )) || { why="-m with more than $BASHOWL_LIMIT files is not covered yet"; return 1; }
  for p in "${names[@]}"; do [[ $p == /* ]] && abs+=("${p%/}"); [[ $p == - ]] && { why="-m with the name - is not covered yet"; return 1; }; done
  for p in "${nm[@]}"; do                                                   # the archive has the names without a / in front
    for q in "${abs[@]}"; do [[ /${p%/}/ == "$q"/* ]] && { [[ -e $p ]] && { why="$p and /$p are both there"; return 1; }; p=/$p; break; }; done
    if [[ $p == */ ]]; then p=${p%/}; [[ -d $p ]] || { why="zip calls a folder $p, and that could not be found"; return 1; }; dirs+=("$p")
    else [[ -e $p || -L $p ]] && ! [[ -d $p && ! -L $p ]] || { why="zip calls a file $p, and that could not be found"; return 1; }; files+=("$p"); fi
  done
  _owl_once "${files[@]}" || return; files=("${reply[@]}")
  for p in "${keys[@]}"; do away[$p]=1; done
  for p in "${files[@]}"; do [[ $p -ef $to ]] && { why="$to is also among the files it packs"; return 1; }; done
  if (( ${#dirs[@]} )); then
    readarray -d '' -t dirs < <(printf '%s\0' "${dirs[@]}" | LC_ALL=C sort -rzu)
    for p in "${dirs[@]}"; do                                               # what is deepest comes first
      [[ -L $p ]] && continue
      q=$(realpath -- "$p"); [[ ${away[$q]} || $q == "$(realpath -- .)" && $p != . ]] && continue
      [[ $(realpath -m -- "$to") == "$q"/* ]] && continue
      [[ $p == . || $p == */. || $p == .. || $p == */.. ]] && continue
      while IFS= read -r -d '' x; do [[ ${away[$q/$x]} ]] || continue 2; done < <(find "${p/#-/./-}/" -mindepth 1 -maxdepth 1 -printf '%f\0' 2>/dev/null)
      _owl_read "$p" || { why="you may not look inside $p"; return 1; }
      away[$q]=1; files+=("$p"); kind[$p]=d
    done
  fi
  (( ! me )) || for p in "${files[@]}"; do                                 # zip only warns about what it cannot delete
    q=$(realpath -s -- "$p"); q=${q%/*}; [[ $p == /* || $q/ != "$PWD"/* ]] || { q=${q#"$PWD"}; q=.$q; }; q=${q:-/}   # they may be able to go on from here, but not get here
    _owl_may wx "$q" && { [[ ! -k $q ]] || _owl_owns "$q" || _owl_owns_name "$p"; } || { why="you may not delete $p, and zip only says so after it has packed it"; return 1; }
  done
  del+=("${files[@]}"); args+=("${files[@]}")
  (( ${#files[@]} )) && note+=("the archive holds what was in the old files")
}
