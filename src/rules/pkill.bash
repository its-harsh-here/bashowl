# pkill: stops programs by their name
# kind: 3
# options: -f, -x, -9, -KILL, -15, -TERM
# declined: another-name, -HUP, -u root, -n, -o, -P 1, -t pts/0, -e, -i, --signal=9, --exact, --full
# folder: true
# examples:
#   $ pkill no-such-program
#   no process matches no-such-program
#   $ pkill -x no-such-program
#   no process matches no-such-program
#   $ pkill -9 no-such-program
#   no process matches no-such-program
#   $ pkill -u root no-such-program
#   no preview: -u is not covered yet
#   $ pkill $(cat name)
#   no preview: $(cat name) is only known once it runs

_owl_pkill() {
  (( $# )) || { last=fail; return; }; _owl_words "$@" || return
  [[ $as ]] && { why="$cmd reaches only what belongs to $login, and that is not covered yet"; return; }
  local o=() l f; type -P pgrep >/dev/null || { why="this needs pgrep, from the procps package"; return; }
  for f in "${flags[@]}"; do case $f in -f) o+=(-f) ;; -x) o+=(-x) ;; -9 | -KILL | -TERM | -15) ;; *) why="$f is not covered yet"; return ;; esac; done
  (( ${#args[@]} )) || return; (( ${#args[@]} == 1 )) || { why="more than one name is not covered yet"; return; }
  [[ $cmd == killall ]] && o=(-x)
  readarray -t l < <(pgrep -l "${o[@]}" -- "${args[0]}" 2>/dev/null); l=("${l[@]#* }")
  if (( ${#l[@]} )); then warn+=("stops ${#l[@]} process$( (( ${#l[@]} > 1 )) && echo es): ${l[*]:0:6}"); else _owl_fails "no process matches ${args[0]}"; fi
}
