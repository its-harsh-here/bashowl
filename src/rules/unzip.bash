# unzip: unpacks zip archives. Asks the real unzip with -Z what is in the archive
# kind: 1
# options: -o, -n, -u, -q, -qq, -v, -l, -t, -p, -c, -z, -j, -a, -aa, -b, -C, -D, -DD, -K, -X, -V, -f, -T, -Z, -h, -hh, -P x, -d new, --help
# declined: -M, -B, -L, -LL, -U, -UU, -:, -^, -o-
# folder: mkdir -p web/img old shut; echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; echo '<p>' > web/index.html; echo png > web/img/logo.png; touch -d 2020-01-01 a.log; zip -q a.zip a.log b.log; zip -qr web.zip web/img web; echo '<h1>' > web/index.html; echo new > a.log; rm b.log; cp a.zip 'my files.zip'; head -c 99 a.zip > cut.zip; echo 2 > c; zip -q -P x secret.zip c; rm c; chmod 555 shut; touch -d 2030-01-01 web/index.html; echo no > no.zip
# examples:
#   $ unzip -o a.zip
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   $ unzip a.zip
#   overwrites 1 file (4 B): a.log
#   creates 1 file: b.log
#   a.log exists, so unzip asks first
#   $ unzip -n a
#   creates 1 file: b.log
#   a.log exists, so unzip leaves it alone
#   $ unzip -u web.zip
#   web/img/logo.png is as new or newer, so unzip leaves it alone
#   $ unzip a.zip -d old
#   creates 2 files: old/a.log  old/b.log
#   $ unzip web.zip -d new
#   creates 2 files and 3 folders: new  new/web  new/web/index.html  new/web/img  new/web/img/logo.png
#   $ unzip -j web.zip -d old
#   creates 2 files: old/index.html  old/logo.png
#   $ unzip "my files.zip" b.log
#   creates 1 file: b.log
#   $ unzip -o web.zip "web/*" -x "*.png"
#   overwrites 1 file (5 B): web/index.html
#   $ unzip a.zip nofile
#   nofile is not in a.zip
#   $ unzip a.zip web.zip
#   web.zip is not in a.zip
#   unzip takes only one archive, and the other names for files in it
#   $ unzip a.zip -d shut
#   no preview: you may not change what is in shut
#   $ unzip a.zip -d no/folder
#   there is no folder no, so unzip will stop
#   $ unzip cut.zip
#   cut.zip is not an archive unzip can read
#   $ unzip secret.zip
#   no preview: some files in secret.zip need a password, and nobody knows yet if it will be right
#   $ unzip nofile.zip
#   nofile.zip does not exist
#   $ unzip -l a.zip
#   $ unzip -p a.zip a.log > new
#   creates 1 file: new
#   $ unzip -t a.zip
#   $ unzip -Z a.zip
#   $ yes | unzip a.zip
#   no preview: a.log exists, and unzip takes what it reads as the answer
#   $ unzip -Y a.zip
#   unzip stops with an error: it does not know -Y

_owl_unzip() {
  _owl_load gzip && _owl_installed || return
  local paged= pass_= tests= shows= w v i=0 all names=() skip=() given_= skipping= after= done_= dir= f= over_= fresh= newer= flat_= only= set_= opts=() plain err c= says=() nm=() ty=() dt=() locked=
  local -A at=() real_=() new=() had=(); local order=() n q P K T asked=0 left_=0 bad_=0 j line rest
  for w in UNZIP UNZIPOPT ZIPINFO ZIPINFOOPT; do _owl_environment "$w" || return; [[ ${reply[0]} ]] && { why="unzip also takes options from $w here"; return; }; done
  _owl_pack_all "$@" || return; all=("${reply[@]}"); args=()
  [[ ${all[0]} == -Z* || ${all[0]} == --help ]] && { last=maybe; return; }                  # zipinfo, which only reads
  while (( i < ${#all[@]} )); do                                            # options stand before the archive. After it come names, and only -x and -d
    w=${all[i]}; [[ $w == -?* ]] || break; (( i++ )); w=${w:1}
    while [[ $w ]]; do
      v=${w:0:1} w=${w:1}
      case $v in
        o) over_=${over_:-o} ;; n) over_=n ;; u) newer=1 ;; f) fresh=1 ;; j) flat_=1 ;; [lvz]) only=$v ;; t) only=t tests=1 ;; [cp]) only=c shows=1 ;; C) opts+=(-C) ;; T) set_=1 ;;
        [aqbDKXV]) ;; M) paged=1 ;; h) return ;;
        d) [[ $given_ ]] && { _owl_fails "unzip stops with an error: it takes -d only once"; return; }; if [[ $w ]]; then dir=$w w=; else dir=${all[i++]}; fi; given_=1 ;;
        P) [[ $pass_ ]] && { why="-P twice is not covered yet"; return; }; pass_=1; if [[ $w ]]; then w=; else (( i++ )); fi ;;
        x) why="-x before the archive is not covered yet"; return ;;
        [BLUOIW:^-]) why="-$v is not covered yet"; return ;;
        *) _owl_fails "unzip stops with an error: it does not know -$v"; return ;;
      esac
    done
  done
  [[ $i -lt ${#all[@]} ]] || { [[ $only == v ]] || last=fail; return; }
  f=${all[i++]}
  while (( i < ${#all[@]} )); do
    w=${all[i++]}
    case $w in
      -d*) if [[ ! $given_ ]]; then                                         # a second one is the name of a file in it
          if [[ $w != -d ]]; then dir=${w:2}; elif (( i < ${#all[@]} )); then dir=${all[i++]}; else _owl_fails "unzip stops with an error: it needs a folder after -d"; return; fi
          given_=1 after=${names[0]+1}${skipping:+1} done_=$skipping skipping=; continue
        fi ;;
      -x) [[ $done_ ]] && { why="a second -x is not covered yet"; return; }; [[ $skipping ]] || { skipping=1 after=; continue; } ;;
    esac
    [[ $after ]] && { why="unzip leaves out the names after -d here, and that is not covered yet"; return; }
    case $w in *) [[ $w == -* ]] && w="[-]${w:1}"; if [[ $skipping ]]; then skip+=("$w"); else names+=("$w"); fi ;;
    esac
  done
  [[ $given_ && ! $dir ]] && { why="an empty word after -d is not covered yet"; return; }
  if [[ ! -e $f ]]; then
    if [[ -e $f.zip ]]; then f+=.zip; elif [[ -e $f.ZIP ]]; then f+=.ZIP
    elif [[ $f == *[*?[]* ]] && compgen -G "$f" >/dev/null; then why="a pattern for the archive itself is not covered yet"; return
    else _owl_missing "$f"; return; fi
  fi
  args=("$f")
  [[ $fresh && $over_ == n || $tests && $shows || $newer$fresh && $tests$shows ]] && { _owl_fails "unzip stops with an error: these options do not go together"; return; }
  if [[ -d $f ]]; then _owl_fails "$f is a folder, not an archive"; return; fi
  [[ -f $f ]] || { why="$f is not a plain file, so what is in it is only known once it runs"; return; }
  _owl_read "$f"; case $? in 1) _owl_fails "you may not read $f"; return ;; 2) why="you may not read $f, so I cannot look inside"; return ;; esac
  if [[ $set_ ]]; then
    (( ${#names[@]} + ${#skip[@]} )) && { why="-T with names is not covered yet"; return; }
    timeout -s KILL .2 unzip -Z -h "${f/#-/./-}" &>/dev/null </dev/null || { _owl_fails "$f is not an archive unzip can read"; return; }
    [[ $only ]] && { _owl_unzip_whole -t || { why="$f may be damaged, and then -T does nothing"; return; }; }
    chg+=("$f") what='the time of'; note+=("-T gives the archive the time of the newest file in it$([[ $only ]] || echo ', and unpacks nothing')"); needs=owner; return; fi
  [[ $paged && ! $only ]] && { why="with -M it stops after each screen, and a q ends it there"; return; }
  if [[ $only ]]; then
    last=unknown; [[ $sep == @('&&'|'||') ]] && { _owl_unzip_whole -t; case $?${names[0]+.}${skip[0]+.} in 0) last=ok ;; 124* | 137*) ;; *) last=maybe ;; esac; }; return
  fi
  local read_=; _owl_unzip_list; [[ $why || $last == fail && ${#nm[@]} -eq 0 && ( ! $given_ || ! $read_ ) ]] && return
  if [[ $given_ ]]; then
    c=${dir%"${dir##*[!/]}"}; c=${c:-/}
    if [[ -d $c ]]; then [[ -x $c ]] && _owl_may x "$c" || { why="you may not look inside $c"; return; }
    elif [[ ! -e $c ]] && (( me != EUID )) && _owl_hidden "$c"; then return
    elif [[ $fresh ]]; then why="$c is not there, and with -f unzip then works in this folder"; return
    elif [[ -e $c || -L $c ]]; then _owl_fails "$c is not a folder, so unzip will stop"; return
    elif [[ $c == */* && ! -d ${c%/*}/ ]]; then _owl_fails "there is no folder ${c%/*}, so unzip will stop"; return
    else make+=("$c"); kind[$c]=d; fi
    [[ $c == / ]] || c+=/
  fi
  (( ${#nm[@]} )) || { needs=folder; return; }
  _owl_unzip_whole -t; case $? in
    0) ;; 124 | 137) note+=("only right if $f is not damaged: that takes too long to check") ;;
    *) why="$f may be damaged: unzip -t finds an error in it"; return ;; esac
  at=([/]=$c) real_=([/]=$(realpath -m -- "${c:-.}")); real_[/]=${real_[/]%/}
  [[ $newer$fresh ]] && { _owl_unzip_times || return; }
  for j in "${!nm[@]}"; do _owl_unzip_put "${nm[j]}" "${ty[j]}"; [[ $why ]] && return; done
  for q in "${order[@]}"; do if [[ ${had[$q]} ]]; then over+=("$q"); swap[$q]=1; else make+=("$q"); [[ ${new[$q]} == d ]] && kind[$q]=d; [[ ${new[$q]} == l ]] && kind[$q]=l; fi; done
  needs=folder args+=("${make[@]:n[2]}" "${over[@]:n[1]}")
}
_owl_unzip_whole() { timeout -s KILL .2 unzip "$@" -qq -- "${f/#-/./-}" &>/dev/null </dev/null; }
_owl_unzip_list() { # what is in it, into nm, ty and dt. The real unzip knows which names fit a pattern
  local m v h s x z code l=() e=0
  [[ ${f##*/} == *[*?[\\]* ]] && { why="an archive with * ? [ or \\ in its name is not covered yet"; return; }
  while IFS= read -r line; do
    case $line in
      '='*) code=${line#=} ;;
      "caution: excluded"*) w=${line##*not matched:  }; w=${w/#\[-\]/-}; says+=("$w is not in $f") ;;
      "caution: "*"filename not matched:  "*) w=${line##*not matched:  }; w=${w/#\[-\]/-}; says+=("$w is not in $f"); last=fail; [[ $w == *.zip && -e $w ]] && says+=("unzip takes only one archive, and the other names for files in it") ;;
      [-dl?bcps][-r][-w]* | [-dl?bcps]?[-w]*" "*.*" "*)
        read -r m v h s x z rest <<< "$line"                                # mode, version, system, size, kind of text, method, then the time and the name
        line=${line#*" $z "}; w=${line%% *} q=${line#"$w "}
        (( ${#nm[@]} >= 1000 || ${#nm[@]} >= BASHOWL_LIMIT )) && { more=1 last=unknown; break; }
        [[ $w =~ ^[0-9]{8}\.[0-9]{6}$ && $q ]] || { why="the list of $f could not be read"; return; }
        [[ $x == [A-Z]* ]] && locked=1
        [[ $q == *['^\\?']* || $q == *\;+([0-9]) || $q == /* || /$q/ == */@(.|..)/* || $q == *//* ]] && { why="$f has unusual names in it"; return; }
        case $m in l*) m=l ;; d*) m=d; [[ $q == */ ]] || { why="$f has unusual names in it"; return; } ;; [-?]*) m=f ;; *) why="$f has something else than files in it"; return ;; esac
        [[ $q == */ ]] && m=d q=${q%/}
        nm+=("$q") ty+=("$m") dt+=("$w") ;;
      *"cannot find"* | *"End-of-central-directory signature not found"* | *"zipfile corrupt"* | *"error ["*) e=1 ;;
      Empty\ zipfile*) _owl_fails "there is nothing in $f"; return ;;
      "Archive: "* | "Zip file size"* | [0-9]*" file"*) ;;
      "") ;;
      *warning* | *error*) e=1 ;;
    esac
  done < <(LC_MESSAGES=C unzip -Z -s -T -h "${opts[@]}" "$f" "${names[@]}" ${skip[0]+-x "${skip[@]}"} 2>&1 </dev/null; printf '\n=%s\n' "$?")
  (( e )) && { if (( ${#nm[@]} )); then why="$f may be damaged"; else _owl_fails "$f is not an archive unzip can read"; fi; return; }
  [[ $locked ]] && { why="some files in $f need a password, and nobody knows yet if it will be right"; return; }
  read_=1 note+=("${says[@]:0:2}"); (( ${#nm[@]} )) || { [[ $last == fail ]] || _owl_fails "there is nothing to unpack in $f"; }
}
_owl_unzip_times() { # seconds since 1970 for every file in the list, into dt
  local l=() w
  for w in "${dt[@]}"; do l+=("${w:0:4}-${w:4:2}-${w:6:2} ${w:9:2}:${w:11:2}:${w:13:2}"); done
  readarray -t dt < <(printf '%s\n' "${l[@]}" | date -f - +%s 2>/dev/null)
  (( ${#dt[@]} == ${#l[@]} )) || { why="the times in $f could not be read"; return 1; }
}
_owl_unzip_in() { # folder in the archive : P becomes its place, with a / at the end. What is missing is made. Fails when nothing can go there
  P=${at[/$1]} K=${real_[/$1]}; [[ $P != '!' ]] || return; [[ $1 && ! ${at[/$1]+x} ]] || return 0
  local b=${1##*/} up=; [[ $1 == */* ]] && up=${1%/*}
  _owl_unzip_in "$up" || { at[/$1]='!'; return 1; }
  b=$P$b
  if [[ ${new[$b]} ]]; then
    [[ ${new[$b]} == l ]] && { why="$f makes the link $b and then puts files behind it"; return 1; }
    [[ ${new[$b]} == d ]] || { at[/$1]='!'; return 1; }; K+=/${1##*/}
  elif [[ -d $b ]]; then
    if [[ -L $b ]]; then K=$(realpath -- "$b"); for up in "${real_[@]}"; do [[ $up == "$K" ]] && { why="$f puts files into $b and also where that link leads"; return 1; }; done; else K+=/${1##*/}; fi
  elif [[ -e $b || -L $b ]]; then at[/$1]='!'; return 1
  elif [[ $fresh ]]; then (( me == EUID )) || _owl_hidden "$b"; at[/$1]='!'; return 2
  else new[$b]=d; order+=("$b"); K+=/${1##*/}; fi
  P=$b/ at[/$1]=$P real_[/$1]=$K
}
_owl_unzip_put() { # name type : one name from the list. j is its number
  local n=$1 t=$2 d= q s
  if [[ $flat_ ]]; then [[ $t == d ]] && return; n=${n##*/}; elif [[ $t == d ]]; then d=$n; elif [[ $n == */* ]]; then d=${n%/*}; fi
  if ! _owl_unzip_in "$d"; then
    [[ $why || $fresh && ! -e $c$d && ! -L $c$d ]] || { (( bad_++ )) || _owl_fails "$c$d is not a folder, so nothing can go into it"; last=fail; }; return
  fi
  [[ $t == d ]] && return
  q=$P${n##*/}
  if [[ ${new[$q]} ]]; then
    [[ ${new[$q]} == d || $newer$fresh ]] && { why="$f has $n twice"; return; }
    [[ $over_ == n ]] && return
    [[ $over_ ]] || _owl_unzip_asks "$q" || return
    [[ ${new[$q]} == "$t" ]] || new[$q]=$t; return
  fi
  if [[ -d $q && ! -L $q ]]; then why="$q is a folder, and $f has a file with that name"; return; fi
  if [[ ! -e $q && ! -L $q ]]; then [[ $fresh ]] && { (( me == EUID )) || _owl_hidden "$q"; return; }; new[$q]=$t; order+=("$q"); return; fi
  if [[ $newer$fresh && ! -L $q ]]; then
    s=$(stat -c %Y -- "$q")
    (( dt[j] - s == 1 && s % 2 )) && { why="$q and the one in $f are almost equally old"; return; }
    (( s >= dt[j] )) && { (( left_++ )) || note+=("$q is as new or newer, so unzip leaves it alone"); return; }
  fi
  [[ $over_ == n ]] && { (( left_++ )) || note+=("$q exists, so unzip leaves it alone"); return; }
  [[ $over_ ]] || _owl_unzip_asks "$q" || return
  new[$q]=$t had[$q]=1; order+=("$q")
}
_owl_unzip_asks() { # name : it is there already
  [[ $stdin ]] && { why="$1 exists, and unzip takes what it reads as the answer"; return 1; }
  (( asked++ )) || note+=("$1 exists, so unzip asks first"); last=maybe
}
