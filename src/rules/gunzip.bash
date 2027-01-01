# gunzip: unpacks files that gzip or compress made, and puts each in the place of the old one
# kind: 1
# options: -a, -c, -d, -f, -h, -k, -l, -L, -n, -N, -q, -r, -S .x, -t, -v, -V, --stdout, --to-stdout, --decompress, --uncompress, --force,
#     --help, --keep, --list, --license, --no-name, --name, --quiet, --silent, --recursive, --suffix=.x, --synchronous, --test, --verbose,
#     --version, --ascii
# declined: -S x
# folder: mkdir -p old logs; for x in a b c d; do echo $x > $x; gzip $x; done; echo new > b; echo 1 > 'my file'; gzip 'my file'; cat a.gz c.gz > two.gz; head -c 9 c.gz > cut.gz; echo 1 > plain; gzip -c plain > logs/x.gz; cp logs/x.gz logs/y.gz; echo 2 > logs/note; cp a.gz secret.gz; chmod 0 secret.gz; echo tar > w.tar; gzip -c w.tar > w.tgz; rm w.tar; echo 5 > hard.gz; ln hard.gz hard2.gz; cp c.gz dir.gz; mkdir dir; echo 1 > was; gzip was; mv was.gz now.gz
# examples:
#   $ gunzip a.gz
#   deletes 1 file (24 B): a.gz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ gunzip a
#   deletes 1 file (24 B): a.gz
#   creates 1 file: a
#   the new file holds what was in the old one
#   $ gunzip -k a.gz "my file.gz"
#   creates 2 files: a  my file
#   $ gunzip b.gz
#   deletes 1 file (24 B): b.gz
#   overwrites 1 file (4 B): b
#   b exists, so gunzip asks first
#   the new file holds what was in the old one
#   $ gunzip -f b.gz
#   deletes 1 file (24 B): b.gz
#   overwrites 1 file (4 B): b
#   the new file holds what was in the old one
#   $ yes | gunzip b.gz
#   b exists, so gunzip leaves it alone
#   $ gunzip w.tgz
#   deletes 1 file (30 B): w.tgz
#   creates 1 file: w.tar
#   the new file holds what was in the old one
#   $ gunzip -N now.gz
#   deletes 1 file (26 B): now.gz
#   creates 1 file: was
#   the new file holds what was in the old one
#   $ gunzip cut.gz
#   cut.gz is not a file gunzip can unpack
#   $ gunzip a.gz cut.gz
#   no preview: one of these files is damaged or something else, and gunzip may stop there
#   $ gunzip plain
#   plain does not end in .gz, so gunzip skips it
#   $ gunzip -r logs
#   deletes 2 files (56 B): logs/x.gz  logs/y.gz
#   creates 2 files: logs/x  logs/y
#   each new file holds what was in the old one
#   $ gunzip secret.gz
#   you may not read secret.gz
#   $ sudo gunzip secret.gz
#   no preview: you may not read secret.gz, so I cannot look inside
#   $ gunzip dir.gz
#   no preview: dir is a folder, so gunzip cannot unpack dir.gz
#   $ gunzip hard.gz
#   hard.gz has a second name, and gunzip skips such files without -f
#   $ gunzip nofile
#   nofile does not exist
#   $ gunzip -c a.gz > b
#   overwrites 1 file (4 B): b
#   > empties the file first
#   $ gunzip -t a.gz
#   $ zcat x | gunzip

_owl_gunzip() { local un_=1; _owl_load gzip && _owl_gzip "$@"; }
