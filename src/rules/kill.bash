# kill: stops programs by their number
# kind: 3
# options: -9, -KILL, -SIGKILL, -s TERM, -n 9, -l, -L
# declined: %1
# folder: true
# examples:
#   $ kill 99999999
#   there is no process 99999999
#   $ kill -9 99999999
#   there is no process 99999999
#   $ kill 99999998 99999999
#   there is no process 99999998
#   there is no process 99999999
#   $ kill %1
#   no preview: %1 is not covered yet
#   $ kill -l
#   $ kill -0 99999999
#   $ kill -s HUP 99999999
#   there is no process 99999999
#   $ kill $(pidof x)
#   no preview: $(pidof x) is only known once it runs
#   $ kill name
#   no preview: name is not covered yet
#   $ kill -n 15 99999999
#   there is no process 99999999

_owl_kill() {
  (( $# )) || { last=fail; return; }
  local w sig=TERM verb p i t=() want=
  for w in "$@"; do
    _owl_expand "$w" || return
    for p in "${reply[@]}"; do
      if [[ $want ]]; then sig=$p; want=
      elif [[ $p == -[sn] ]]; then want=1
      elif [[ $p == -[lL]* ]]; then return
      elif [[ $p == -?* && ${#t[@]} -eq 0 && $sig == TERM ]]; then sig=${p#-}
      elif [[ $p =~ ^[0-9]+$ ]]; then t+=("$p")
      else why="$p is not covered yet"; return; fi
    done
  done
  sig=${sig#SIG}; type -P ps >/dev/null || { why="this needs ps, from the procps package"; return; }
  case $sig in TERM | 15 | KILL | 9 | INT | 2 | QUIT | 3) verb=stops ;; 0) return ;; STOP | 19 | TSTP | 20) verb=pauses ;; CONT | 18) verb=resumes ;; *) verb="sends signal $sig to" ;; esac
  for p in "${t[@]}"; do
    i=($(ps -o etime=,rss=,comm= -p "$p" 2>/dev/null)); (( ${#i[@]} )) || { _owl_fails "there is no process $p"; continue; }
    warn+=("$verb ${i[*]:2} (running ${i[0]}, $(( (i[1] + 512) / 1024 )) MB)")
    if (( me == EUID )); then builtin kill -0 "$p" 2>/dev/null; else (( ! me )) || [[ $(stat -c %u "/proc/$p" 2>/dev/null) == "$me" ]]; fi || note+=("it belongs to another user, so $( [[ $as ]] && echo "$login may not do this" || echo "this needs sudo")")
  done
}
