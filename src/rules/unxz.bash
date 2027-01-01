# unxz: unpacks files that xz made, and puts each in the place of the old one
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -S .x, -F xz, -C crc32, -0, -9, -e, -T 2, -q, -v, -Q, -h, -H, -V, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --to-stdout, --no-sparse, --suffix=.x, --format=auto, --check=sha256,
#     --ignore-check, --block-size=1MiB, --block-list=1MiB, --memlimit-compress=90%, --memlimit-decompress=90%, --memlimit=90%, -M 90%,
#     --memory=90%, --no-adjust, --threads=2, --flush-timeout=100, --extreme, --fast, --best, --lzma2=preset=1, --x86, --quiet,
#     --verbose, --no-warn, --info-memory, --help, --long-help, --version
# declined: --files, --files0, --files=names, --format=raw, --single-stream
# folder: for x in a b c; do echo $x > $x; xz -T1 $x; done; echo new > b; head -c 20 a.xz > cut.xz; cp a.xz plain; cp a.xz 'my file.xz'; echo l > l; xz -T1 --format=lzma l; echo t > t.tar; xz -T1 t.tar; mv t.tar.xz t.txz; cp a.xz secret.xz; chmod 0 secret.xz
# examples:
#   $ unxz a.xz
#   deletes 1 file (60 B): a.xz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ unxz -k a.xz "my file.xz"
#   creates 2 files: a  my file
#   $ unxz b.xz
#   b exists, so unxz leaves it alone
#   $ unxz -f b.xz
#   deletes 1 file (60 B): b.xz
#   overwrites 1 file (4 B): b
#   the new file holds what was in the old one
#   $ unxz t.txz l.lzma
#   deletes 2 files (85 B): t.txz  l.lzma
#   creates 2 files: t.tar  l
#   each new file holds what was in the old one
#   $ unxz plain
#   plain does not end in .xz, so unxz skips it
#   $ unxz cut.xz
#   cut.xz is not a file unxz can unpack
#   $ unxz secret.xz
#   you may not read secret.xz
#   $ unxz a
#   a does not exist
#   $ unxz -c a.xz > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ unxz -t a.xz

_owl_unxz() { _owl_load xz && _owl_unxz "$@"; }
