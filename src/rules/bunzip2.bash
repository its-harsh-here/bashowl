# bunzip2: unpacks files that bzip2 made, and puts each in the place of the old one
# kind: 1
# options: -c, -d, -z, -f, -t, -k, -s, -q, -1, -9, -v, -h, --stdout, --decompress, --compress, --force, --test, --keep, --small,
#     --quiet, --exponential, --repetitive-best, --repetitive-fast, --fast, --best, --verbose, --help
# declined: -L, -V, --version, --license
# folder: for x in a b c; do echo $x > $x; bzip2 $x; done; echo new > b; head -c 20 a.bz2 > cut.bz2; cp a.bz2 plain; mkdir d; cp a.bz2 d.bz2; cp a.bz2 secret.bz2; chmod 0 secret.bz2; cp a.bz2 'my file.bz2'
# examples:
#   $ bunzip2 a.bz2
#   deletes 1 file (39 B): a.bz2
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ bunzip2 -k a.bz2 "my file.bz2"
#   creates 2 files: a  my file
#   $ bunzip2 b.bz2
#   b exists, so bunzip2 leaves it alone
#   $ bunzip2 -f b.bz2 c.bz2
#   deletes 2 files (78 B): b.bz2  c.bz2
#   overwrites 1 file (4 B): b
#   creates 1 file: c
#   each new file holds what was in the old one
#   $ bunzip2 plain
#   deletes 1 file (39 B): plain
#   creates 1 file: plain.out
#   plain does not end in .bz2, so bunzip2 adds .out to the name
#   the new file holds what was in the old one
#   $ bunzip2 cut.bz2
#   cut.bz2 is not a file bunzip2 can unpack
#   $ bunzip2 a.bz2 cut.bz2
#   no preview: one of these files is damaged or something else, and bunzip2 may stop there
#   $ bunzip2 -f d.bz2
#   no preview: d is a folder, and bunzip2 deletes it if it is empty
#   $ bunzip2 secret.bz2
#   you may not read secret.bz2
#   $ bunzip2 a
#   a does not exist
#   $ bunzip2 -c a.bz2 > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ bunzip2 -t a.bz2

_owl_bunzip2() { _owl_load bzip2 && _owl_bunzip2 "$@"; }
