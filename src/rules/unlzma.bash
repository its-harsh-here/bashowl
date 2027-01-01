# unlzma: unpacks files that lzma made, and puts each in the place of the old one
# kind: 1
# options: -d, -k, -f, -c, -t, -q, -v, --keep, --force, --stdout
# declined: --files, --single-stream
# folder: echo a > a; echo b > b; lzma a; lzma -k b; echo c > c; xz c
# examples:
#   $ unlzma a.lzma
#   deletes 1 file (25 B): a.lzma
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ unlzma -f b.lzma
#   deletes 1 file (25 B): b.lzma
#   overwrites 1 file (2 B): b
#   the new file holds what was in the old one
#   $ unlzma c.xz
#   c.xz is not a file unlzma can unpack

_owl_unlzma() { _owl_load xz && _owl_unlzma "$@"; }
