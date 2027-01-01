# lzma: compresses files the way old versions of xz did, and puts each new file in the place of the old one
# kind: 1
# options: -d, -k, -f, -c, -t, -9, -e, -q, -v, --decompress, --keep, --force, --stdout
# declined: --files, --single-stream
# folder: echo 'GET / 200' > a.log; echo b > b.log; lzma -k b.log
# examples:
#   $ lzma a.log
#   deletes 1 file (10 B): a.log
#   creates 1 file: a.log.lzma
#   the new file holds what was in the old one
#   $ lzma -f b.log
#   deletes 1 file (2 B): b.log
#   overwrites 1 file (25 B): b.log.lzma
#   the new file holds what was in the old one
#   $ lzma b.log.lzma
#   b.log.lzma already ends in .lzma, so lzma skips it

_owl_lzma() { _owl_load xz && _owl_lzma "$@"; }
