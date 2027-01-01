# unzstd: unpacks files that zstd made. It keeps the old file, unless you add --rm
# kind: 1
# options: -z, -d, -t, -l, -k, -f, -c, -q, -v, -n, -C, -r, -T2, -T0, -M128, -B1000, -19, -1, -h, -H, -V, -o new, --compress, --decompress,
#     --uncompress, --test, --list, --keep, --force, --stdout, --quiet, --verbose, --rm, --ultra, --long, --long=27, --fast, --fast=3,
#     --adapt, --check, --no-check, --sparse, --no-sparse, --no-progress, --progress, --content-size, --no-content-size, --single-thread,
#     --threads=2, --threads 2, --memory=128MB, --memlimit=128MB, --memlimit-decompress=128MB, --rsyncable, --size-hint=9,
#     --stream-size=9, --compress-literals, --no-compress-literals, --no-dictID, --zstd=strategy=3, --format=zstd,
#     --output-dir-flat old, --output-dir-flat=old, --priority=rt, --auto-threads=logical, --pass-through, --asyncio, --no-asyncio, -b1, -p,
#     --jobsize=1M, --block-size=1M, --target-compressed-block-size=2000, --row-match-finder, --no-row-match-finder, --help, --version
# declined: --train, --train-cover, --train-fastcover, --train-legacy, --patch-from=a.log, --patch-apply=a.log, --filelist=names,
#     --trace=x, --output-dir-mirror=old, --output-dir-flat=new, --exclude-compressed, --rm -c
# folder: mkdir old; for x in a b c; do echo $x > $x; zstd -q --rm $x; done; echo new > b; head -c 9 a.zst > cut.zst; cp a.zst plain; cp a.zst 'my file.zst'; echo t > t.tar; zstd -q --rm t.tar; mv t.tar.zst t.tzst; cp a.zst secret.zst; chmod 0 secret.zst; echo g > g; gzip g; ln -s a.zst link.zst
# examples:
#   $ unzstd a.zst
#   creates 1 file: a
#   $ unzstd --rm a.zst "my file.zst"
#   deletes 2 files (30 B): a.zst  my file.zst
#   creates 2 files: a  my file
#   each new file holds what was in the old one
#   $ unzstd b.zst
#   overwrites 1 file (4 B): b
#   b exists, so unzstd asks first
#   $ unzstd -f b.zst
#   overwrites 1 file (4 B): b
#   $ unzstd t.tzst
#   creates 1 file: t.tar
#   $ unzstd a.zst -o old/new
#   creates 1 file: old/new
#   $ unzstd plain
#   plain does not end in .zst, so unzstd skips it
#   $ unzstd cut.zst
#   cut.zst is not a file unzstd can unpack
#   $ unzstd -f cut.zst b.zst
#   no preview: one of these files is damaged or something else, and unzstd may stop there
#   $ unzstd link.zst
#   link.zst is a link, and unzstd skips those without -f
#   $ unzstd secret.zst
#   you may not read secret.zst
#   $ unzstd a
#   a does not exist
#   $ cat a.zst | unzstd -o new
#   no preview: what unzstd unpacks comes from somewhere else, so it is only known once it runs
#   $ unzstd -c a.zst > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ unzstd -t a.zst

_owl_unzstd() { _owl_load zstd && _owl_unzstd "$@"; }
