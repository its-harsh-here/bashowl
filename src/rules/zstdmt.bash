# zstdmt: is zstd, with as many threads as there are processor cores
# kind: 1
# options: -d, -t, -f, -q, -v, -T2, -19, -o new, --rm, --long, --threads=2, --stdout, --force
# declined: --train, --filelist=names
# folder: echo 'GET / 200' > a.log; zstd -q a.log -o b.zst; echo 1 > c; zstd -q c
# examples:
#   $ zstdmt a.log
#   creates 1 file: a.log.zst
#   $ zstdmt -d b.zst
#   creates 1 file: b
#   $ zstdmt --rm -f c
#   deletes 1 file (2 B): c
#   overwrites 1 file (15 B): c.zst
#   the new file holds what was in the old one

_owl_zstdmt() { _owl_load zstd && _owl_zstd "$@"; }
