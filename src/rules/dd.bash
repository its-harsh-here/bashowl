# dd: copies a file or a disk, block by block
# kind: 1
# options: if=a.log, of=b.log, bs=1, ibs=1, obs=1, cbs=1, count=1, skip=1, iseek=1, iflag=fullblock, status=none, conv=fsync,
#     conv=sync
# declined: seek=1, oseek=1, oflag=append, conv=notrunc, conv=nocreat, conv=excl
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old
# examples:
#   $ dd if=a.log of=b.log
#   overwrites 1 file (11 B): b.log
#   $ dd if=a.log of=c.log
#   creates 1 file: c.log
#   $ dd if=a.log of=a.log
#   no preview: dd would read and write the same file
#   $ dd if=nofile of=b.log
#   nofile does not exist
#   $ dd if=old of=c.log
#   creates 1 file: c.log
#   old is a folder, so dd has nothing to copy
#   $ dd if=a.log of=old
#   old is a folder, so dd will stop
#   $ dd if=a.log of=nofolder/x
#   there is no folder nofolder, so dd will stop
#   $ dd if=a.log of=/dev/null
#   $ dd if=a.log
#   $ dd if=a.log of=b.log conv=notrunc
#   no preview: writing into part of a file is not covered yet

_owl_dd() {
  local w i to= from= part= sync= none=
  for w in "$@"; do _owl_expand "$w" || return
    for w in "${reply[@]}"; do case $w in
      of=*) to=${w#of=} ;; if=*) from=${w#if=} ;; seek=* | oseek=* | oflag=* | conv=*notrunc* | conv=*nocreat* | conv=*excl*) part=1 ;; conv=*sync*) sync=1 ;; count=0) none=1 ;;
    esac; done
  done
  args=(${to:+"$to"} ${from:+"$from"})
  [[ $from && ! -e $from ]] && { _owl_missing "$from"; return; }
  [[ $from ]] && ! _owl_may r "$from" && { _owl_fails "you may not read $from, so dd will stop"; return; }
  [[ $to ]] || { [[ $sync ]] && last=maybe; [[ -d $from && ! $none ]] && last=fail; return 0; }
  if [[ -L $to ]]; then [[ -e $to ]] || { why="$to is a broken link"; return; }; to=$(realpath -- "$to"); to=${to#"$PWD"/}; fi
  if [[ -b $to ]]; then i=($(lsblk -dno SIZE,MODEL -- "$to" 2>/dev/null)); warn+=("writes over the disk $to (${i[*]:-size unknown})")
  elif [[ -c $to || -p $to ]]; then [[ $sync ]] && last=maybe
  elif [[ -d $to ]]; then _owl_fails "$to is a folder, so dd will stop"
  elif [[ $part ]]; then why="writing into part of a file is not covered yet"
  elif [[ -e $to && $from -ef $to ]]; then why="dd would read and write the same file"
  elif [[ -e $to ]]; then over+=("$to")
  elif [[ $to != */* || -d ${to%/*}/ ]]; then make+=("$to")
  elif (( me != EUID )) && _owl_hidden "$to"; then return
  else _owl_fails "there is no folder ${to%/*}, so dd will stop"; fi
  [[ -d $from && ! $none ]] && _owl_fails "$from is a folder, so dd has nothing to copy"
}
