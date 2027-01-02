# find: looks for files, deletes them with -delete, and writes lists of them with -fprint
# kind: 1
# options: -delete, -name '*.log', -iname '*.LOG', -path './*', -ipath './*', -wholename './*', -iwholename './*', -regex '.*log', -iregex '.*LOG',
#     -regextype egrep, -type f, -xtype l, -xtype f, -lname x, -ilname x, -size +1k, -perm 644, -user root, -group root, -uid 0, -gid 0, -links 1,
#     -newer a.log, -newermt 2020-01-01, -anewer a.log, -cnewer a.log, -mtime +1, -atime +1, -ctime +1, -mmin +1, -amin +1, -cmin +1, -daystart, -used 1,
#     -inum 1, -samefile a.log, -fstype ext4, -maxdepth 1, -mindepth 1, -depth, -d, -xdev, -mount, -noleaf, -ignore_readdir_race,
#     -noignore_readdir_race, -warn, -nowarn, -follow, -prune, -quit, -empty, -readable, -writable, -executable, -nouser, -nogroup,
#     -print, -print0, -printf x, -ls, -fprint x, -fprint0 x, -fprintf x y, -fls x, -not -name x, ! -name x, -a -name x, -and -name x, -help, --help,
#     -version, --version
# declined: -exec rm {} +, -execdir rm {} +, -ok rm {} \;, -okdir rm {} \;, -files0-from x, -true, -false
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir -p old/sub new/a/b; echo x > old/c.txt
# examples:
#   $ find old -name c.txt -delete
#   deletes 1 file (2 B): old/c.txt
#   $ find . -name a.log -delete
#   deletes 1 file (10 B): a.log
#   $ find old -type d -delete
#   deletes 1 folder: old/sub
#   folders that still hold other files stay
#   $ find old -name sub -delete
#   deletes 1 folder: old/sub
#   $ find new -type d -empty -delete
#   deletes 3 folders: new/a/b  new/a  new
#   $ find . -name nothing -delete
#   $ find nofolder -delete
#   nofolder does not exist
#   $ find . -name a.log
#   $ find . -name '*.log' -fprint found.txt
#   creates 1 file: found.txt
#   $ find old -fls a.log
#   overwrites 1 file (10 B): a.log
#   $ find . -fprint0 nofolder/found.txt
#   there is no folder nofolder, so find stops
#   $ find old -name c.txt -fprint gone.txt -delete
#   deletes 1 file (2 B): old/c.txt
#   creates 1 file: gone.txt
#   $ find . -name '*.log' -fprint gone.txt -delete
#   no preview: find may delete gone.txt, which it writes, too
#   $ find . -name a.log -exec rm {} +
#   no preview: -exec runs a program for each match
#   $ find . -prune -delete
#   find refuses -prune together with -delete
#   $ find . -name b.log -delete -quit
#   deletes 1 file (11 B): b.log
#   $ find -L old -type f -delete
#   deletes 1 file (2 B): old/c.txt
#   $ find . -name a.log b.log -delete
#   find stops with an error: paths must precede expression: 'b.log'
#   $ find . -name b.log -delete -false
#   no preview: -false after -delete is not covered yet

_owl_find() { # looks with the same words, but writes down a name wherever the real one would delete it
  (( $# )) || return
  local w x= y= lead=() run=() try=() roots=() real=() list=() wrote=() dirs=() links=() keys=() mounts=() mounted= busy=() del_it= bad= prune= deep= empty_now= like= through= ends= hard= hard_late= quit= xl= links_matter= mix= only_files= started= late= able= stop= t s p q h n err stay=; local -A left=() is=() dot=()
  for w in "$@"; do
    _owl_expand "$w" || return
    for w in "${reply[@]}"; do
      if [[ $stop ]]; then continue; fi
      if [[ $x ]]; then                                                  # this word belongs to the one before it
        y=$x x=
        case $y in
          -D) [[ $w == help ]] && { last=ok; return; }; continue ;;      # the rest of -D only prints more
          -type) [[ $w == f && ! $del_it ]] && only_files=1 ;;
          -xtype) if [[ $w == l ]]; then xl=1; else links_matter=$y; fi ;;
          -files0-from) bad=$y ;;
          -printf) try+=("$w"); continue ;;
          -fprint | -fprint0 | -fls) wrote+=("$w"); continue ;;
          -fprintf) wrote+=("$w"); x=-printf; continue ;;
        esac
        run+=("$w"); try+=("$w"); continue
      fi
      if [[ ! $started ]]; then
        case $w in
          -P) (( ${#roots[@]} )) || { lead+=("$w"); continue; } ;;
          -H | -L) (( ${#roots[@]} )) || { lead+=("$w"); through=$w; continue; } ;;
          -D) (( ${#roots[@]} )) || { x=$w; continue; } ;;
          -O*) (( ${#roots[@]} )) || { lead+=("$w"); continue; } ;;
          --) (( ${#roots[@]} )) || { started=--; continue; } ;;
        esac
      fi
      [[ $w == -?* || $w == [\(!] ]] && started=1
      [[ $started == 1 ]] || { roots+=("$w"); continue; }
      [[ $del_it ]] && case $w in                                        # find reports an error when it looks at a file that is gone
        -delete | -empty | -ls | -fls | -printf | -fprintf | -links | -*able | -type | -xtype | -*lname | -size | -perm | -user | -group | -[ug]id | -no[gu]* | -newer* | -[acm]newer | -[acm]time | -[acm]min | -used | -inum | -samefile | -fstype | -context) late=1 ;;
      esac
      case $w in
        -exec | -execdir | -ok | -okdir) why="$w runs a program for each match"; return ;;
        -delete) del_it=1; run+=('(' -depth -printf '%y\t%s\t%n\t%p\0' ')'); try+=(-depth -print); continue ;;
        -print | -print0 | -ls) run+=(-printf ''); try+=(-print); continue ;;    # their output would mix with ours
        -printf) x=$w; run+=(-printf ''); try+=(-printf); continue ;;
        -fprint | -fprint0 | -fls) x=$w; run+=(-printf ''); try+=(-print); continue ;;
        -fprintf) x=$w; run+=(-printf ''); try+=(-printf); continue ;;
        -help | --help | -version | --version) stop=1; continue ;;         # prints that as soon as it gets there
        -true | -false) [[ $del_it ]] && bad="$w after" ;;         # find may then skip the deleting altogether
        -readable | -writable | -executable) able=$w ;;                    # for a link, these ask about the file it points to
        -quit) ends=1; [[ $del_it ]] && quit=1 ;; -links) x=$w; if [[ $del_it ]]; then hard_late=1; else hard=1; fi ;; -follow) through=$w ;;
        -prune) prune=1 ;; -depth | -d) deep=1 ;;
        -empty) [[ $del_it ]] || { empty_now=1; run+=('(' -type d -o -empty ')'); try+=("$w"); continue; } ;;
        '!' | -not | -o | -or | ,) mix=1 ;;
        '(' | ')' | -a | -and | -xdev | -mount | -xautofs | -daystart | -noleaf | -warn | -nowarn | -ignore_readdir_race | -noignore_readdir_race | -nouser | -nogroup) ;;
        -name | -iname | -path | -ipath | -wholename | -iwholename | -regex | -iregex | -lname | -ilname | -type | -xtype | -size | -perm | -user | -group | -uid | -gid | -files0-from) x=$w ;;
        -newer* | -[acm]newer | -samefile) x=$w like=$w ;;
        -[acm]time | -[acm]min | -used | -inum | -fstype | -context | -regextype | -maxdepth | -mindepth) x=$w ;;
        -*) bad="$w, which bashowl does not know," ;;
      esac
      run+=("$w"); try+=("$w")
    done
  done
  if [[ $stop ]]; then
    (( ${#wrote[@]} )) && why="an option that ends find together with one that writes a file is not covered yet"; last=ok; return
  fi
  if [[ ! $del_it ]] && (( ! ${#wrote[@]} )); then                        # it only looks
    if [[ $bad == *know, && $(command find --help 2>/dev/null) == *" ${bad%%,*}"* ]]; then why="${bad%%,*} is not covered yet"; return; fi    # else find knows it no more than we do
    last=unknown; for p in "${roots[@]}"; do [[ -e $p || -L $p ]] || last=${ends:+maybe}; [[ $last ]] || last=fail; done; return
  fi
  [[ $bad == *know, ]] && { why="${bad%%,*} is not covered yet"; return; }
  [[ $bad == -files0-from ]] && { why="a list of folders in a file is not covered yet"; return; }
  # is it a mistake? find says so before it looks for the first file, and there it finds none
  [[ $x ]] && err="it needs one more word after $x" || err=$(LANGUAGE=en find "${lead[@]}" /dev/null/x "${try[@]}" 2>&1 >/dev/null </dev/null)
  if [[ $x || $err != *"/dev/null/x"*": "* ]]; then
    (( ${#wrote[@]} )) && { why="find may write files before it finds the mistake in this line"; return; }
    while [[ $err == "find: warning: "*$'\n'* ]]; do err=${err#*$'\n'}; done; err=${err%%$'\n'*}; err=${err#find: }; _owl_fails "find stops with an error: ${err//\`/\'}"; return
  fi
  [[ $del_it && $prune && ! $deep ]] && { (( ${#wrote[@]} )) && why="find refuses -prune together with -delete, but may write files first" || _owl_fails "find refuses -prune together with -delete"; return; }
  if [[ ! $del_it ]]; then
    args=("${wrote[@]}"); _owl_opens "${wrote[@]}" || return
    for p in "${roots[@]}"; do                                             # find has made this file by the time it looks for it
      [[ -e $p || -L $p || $p == */ ]] || { _owl_real "$p" "${wrote[@]}" || return; for q in "${real[@]:1}"; do [[ $q != "$real" ]] || continue 2; done; }
      list+=("$p")
    done
    (( ${#list[@]} || ! ${#roots[@]} )) || return 0; roots=("${list[@]}")
    command timeout --foreground 0.2 find "${lead[@]}" "${roots[@]}" "${run[@]}" &>/dev/null </dev/null; case $? in 0) ;; 124) last=unknown ;; *) last=fail ;; esac
    (( me == EUID )) || [[ $me$last == 0ok ]] || last=maybe; return        # they may not open the same folders as you
  fi

  args=("${roots[@]:-.}")
  [[ $like ]] && (( ${#wrote[@]} )) && bad="$like and a file that find writes, together with"   # that file may be the one it compares with
  [[ $mix && $empty_now ]] && bad='-empty with "or" or "not", together with'; [[ $quit && $empty_now ]] && bad='-empty and -quit together with'; [[ $quit && $late ]] && bad='a test and -quit after'
  [[ $hard_late && $mix$quit ]] && hard=1; [[ $mix && $xl ]] && links_matter=-xtype
  [[ $able && ( $mix || ! $only_files ) ]] && links_matter=$able
  [[ $able ]] && (( me != EUID )) && bad="$able asks about ${login:-root} here, and that with"
  [[ $bad ]] && { why="$bad -delete is not covered yet"; return; }
  for p in "${roots[@]}"; do [[ -e $p || -L $p ]] || _owl_missing "$p"; done; [[ $why ]] && return; [[ $ends && $last == fail ]] && last=maybe    # -quit may come before the missing one
  _owl_real "${args[@]}" || return
  for p in "${!real[@]}"; do for q in "${!real[@]}"; do
    [[ $p != "$q" && "${real[p]%/}/" == "${real[q]%/}"/* ]] && { why="${roots[p]} is also part of ${roots[q]} here"; return; }
  done; done
  if (( ${#wrote[@]} )); then
    roots=("${real[@]}"); _owl_opens "${wrote[@]}" || return; _owl_real "${wrote[@]}" || return
    for p in "${!real[@]}"; do for q in "${roots[@]}"; do
      [[ "${real[p]}/" == "${q%/}"/* ]] && { why="find may delete ${wrote[p]}, which it writes, too"; return; }
    done; done
  fi
  while IFS=$'\t' read -r -d '' t s n p; do
    [[ $p ]] || { more=1 last=fail; (( me == EUID )) || last=maybe; continue; }     # whoever runs it may see more
    (( ${#list[@]} >= BASHOWL_LIMIT )) && { more=1; break; }
    [[ $p == . || ${is[/$p]} ]] && continue; is[/$p]=1
    [[ $hard && ( $t == d || $n != 1 ) ]] && { why="-links counts $p differently once other names of it are gone"; return; }
    [[ $p =~ (^|/)\.\.?/*$ || $p == */ && -L ${p%"${p##*[!/]}"} ]] && { dot[/$p]=1; [[ $empty_now && $t == d ]] || { last=fail stay=${stay:-.}; continue; }; }    # find cannot delete ./ or link/
    list+=("$p"); kind[$p]=$t; size[$p]=$s
    if [[ $t == d ]]; then
      [[ -r $p && -x $p ]] || { why="you may not look inside $p"; return; }
      dirs+=("$p")
    fi
  done < <(find "${lead[@]}" "${args[@]}" "${run[@]}" 2>/dev/null </dev/null || printf 'x\t0\t0\t\0')
  links_matter=${through:-$links_matter}
  if [[ $links_matter ]]; then                                           # does a link lead to something that goes?
    readarray -d '' -t links < <(find "${args[@]}" -type l -print0 2>/dev/null)
    if (( ${#links[@]} )); then
      [[ $through ]] && { why="$links_matter together with -delete is not covered yet where there are links"; return; }
      _owl_real "${links[@]}" || return; is=(); for p in "${real[@]}"; do is[$p]=1; done
      _owl_once "${list[@]}" || return; for p in "${keys[@]}"; do [[ ${is[$p]} ]] && { why="$links_matter may see it when what a link leads to is gone"; return; }; done
      (( ${#links[@]} > 1 )) && for p in "${list[@]}"; do [[ ${kind[$p]} == l ]] && { why="$links_matter may see it when a link is gone"; return; }; done
    fi
  fi
  if (( ${#dirs[@]} )); then                                             # a folder only goes once it is empty
    while IFS= read -r -d '' h; do [[ $h =~ ^\ *([0-9]+)\ (.*)$ ]]; h=${BASH_REMATCH[2]}; left[/${h%"${h##*[!/]}"}]=${BASH_REMATCH[1]}; done < <(printf '%s\0' "${dirs[@]/#-/./-}" | command xargs -0 sh -c 'exec find "$@" -mindepth 1 -maxdepth 1 -printf "%H\0"' x 2>/dev/null | command uniq -zc)
  fi
  (( ${#list[@]} )) && { _owl_load rm && _owl_mounts; mounted=" ${mounts[*]} "; }
  real=("${list[@]}") list=()
  for p in "${real[@]}"; do
    h=$p; [[ $h == -* ]] && h=./$h; h=${h%"${h##*[!/]}"}
    if [[ ${kind[$p]} == d ]]; then
      if (( ${left[/$h]:-0} )); then [[ $empty_now ]] || stay=1; continue; fi
      [[ ${dot[/$p]} ]] && { last=fail; continue; }
    fi
    if [[ $mounted == *"/${h##*/} "* && ${kind[$p]} != l && $mounted == *" $(realpath -- "$p") "* ]]; then busy+=("$p"); continue; fi   # a single file can be attached too
    list+=("$p"); [[ $h == */* ]] && h=${h%/*} && h=/${h%"${h##*[!/]}"} && left[$h]=$(( ${left[$h]:-1} - 1 ))
  done
  [[ $quit && $stay${busy[0]} ]] && { why="-quit after a folder that find cannot delete is not covered yet"; return; }
  [[ $stay == 1 ]] && _owl_fails "folders that still hold other files stay"
  case ${#busy[@]} in 0) ;; 1) _owl_fails "${busy[0]} is where a disk or folder is attached, so it stays" ;; *) _owl_fails "disks or folders are attached at ${busy[0]} and ${busy[1]}, so these stay" ;; esac
  (( me == EUID || me == 0 )) || late=1                                      # they may not open the same folders as you
  del+=("${list[@]}"); [[ $late && $last != fail ]] && last=maybe
}
