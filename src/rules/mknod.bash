# mknod: makes pipes and the files that stand for devices
# kind: 1
# options: -Z, -m 600, --mode=600, --context
# declined: --context=some
# folder: echo 'GET / 200' > a.log; mkdir old closed; ln -s nowhere lost; chmod 0 closed
# examples:
#   $ mknod pipe p
#   creates 1 file: pipe
#   $ mknod old/pipe p
#   creates 1 file: old/pipe
#   $ mknod "my pipe" p
#   creates 1 file: my pipe
#   $ mknod a.log p
#   a.log exists already
#   $ mknod lost p
#   lost exists already
#   $ mknod nofolder/pipe p
#   there is no folder nofolder
#   $ mknod disk b 8 0
#   only root may make a device
#   $ mknod disk b 8
#   mknod needs two numbers after b
#   $ mknod pipe p 1 2
#   mknod will refuse 1, because nothing may come after p
#   $ mknod disk x 8 0
#   mknod does not know the type x, only b, c, u and p
#   $ mknod disk b 8 zero
#   zero is not a number mknod can use
#   $ mknod -m 9 pipe p
#   9 is not a mode, so mknod will refuse
#   $ mknod closed/pipe p
#   no preview: you may not look inside closed

_owl_mknod() {
  _owl_load chmod && _owl_load mkfifo || return
  local opts n i k; local -A val=()
  _owl_all "$@" && _owl_options Zm: 'mode/m: context/Z::' "${reply[@]}" || return
  [[ ${val[Z]} ]] && { why="--context=${val[Z]} is not covered yet"; return; }
  _owl_new_mode || return
  (( ${#args[@]} > 1 )) || { last=fail; return; }
  n=4; [[ ${args[1]} == p* ]] && n=2
  (( ${#args[@]} < n )) && { _owl_fails "mknod needs two numbers after ${args[1]}"; return; }
  (( ${#args[@]} > n )) && { _owl_fails "mknod will refuse ${args[n]}, because nothing may come after ${args[n-1]}"; return; }
  if [[ ${args[1]} != p* ]]; then
    [[ ${args[1]} == [bcu]* ]] || { _owl_fails "mknod does not know the type ${args[1]}, only b, c, u and p"; return; }
    for i in "${args[@]:2}"; do
      [[ $i =~ ^(0[xX][0-9a-fA-F]+|0[0-7]*|[1-9][0-9]*)$ ]] || { _owl_fails "$i is not a number mknod can use"; return; }
      (( ${#i} < 8 )) || { why="a device number as large as $i is not covered yet"; return; }
    done
    (( args[2] < 4096 && args[3] < 1048576 )) || { why="device numbers as large as these are not covered yet"; return; }
  fi
  n=${#make[@]}; _owl_new "${args[0]}"; [[ $why || ${args[1]} == p* ]] && return
  (( ${#make[@]} > n )) || return 0
  if (( EUID )) && [[ ! $root ]]; then make=("${make[@]:0:n}"); _owl_fails "only root may make a device"; return; fi
  while read -r k i; do [[ $k == CapBnd: ]] && break; done 2>/dev/null </proc/self/status
  if [[ $k == CapBnd: ]] && (( ! (16#$i >> 27 & 1) )); then make=("${make[@]:0:n}"); _owl_fails "in this container, not even root may make a device"; return; fi
  read -r k i opts 2>/dev/null </proc/self/uid_map && [[ "$k $i $opts" != '0 0 4294967295' ]] && { why="in a container like this one, root may not be allowed to make a device"; return; }
  k=char; [[ ${args[1]} == b* ]] && k=block; i=$(( args[2] )):$(( args[3] ))
  if [[ -e /sys/dev/$k/$i ]]; then i=$(realpath -- "/sys/dev/$k/$i"); note+=("${args[0]} will be another way to reach the device ${i##*/}"); else note+=("there is no device $i at the moment"); fi
}
