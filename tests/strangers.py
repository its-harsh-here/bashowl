#!/usr/bin/env python3
"""What may root do in a container that an ordinary user started? Some files there belong to users it doesn't know. Each preview is compared with a real run.

    python3 tests/strangers.py                  Debian 13 (needs podman, as an ordinary user)
    python3 tests/strangers.py 12 fedora        other systems; the names are in tests/images.py

One container makes the files. The next one knows fewer users, so to its root some of them are strangers' files. That is done twice: nobody
(65534) is unknown there too, or it is a user like any other. Each command is previewed in root's shell, and with sudo by an ordinary user.
"""

import collections, os, re, shutil, subprocess, sys, tempfile
import images

SRC = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'src')
TOOL = os.getuid() and shutil.which('podman') or sys.exit('This needs podman, started by an ordinary user.')
CASES = '''chown 0 mine|chown 5 theirs|chown 5 daemons|chown 5 nobodys|chown 5000 mine|chown 5000:0 mine|chown :5000 mine|chown -R 5 .|chown -R 0:0 tree|chown 5 mygroup|chgrp 5 theirs
chgrp 5000 mine|chgrp 5 daemons|chown --from=0 5 mine theirs|chown -h 5 link|chown 5 link|chown 5 secret|chown : theirs|chown 5 mine theirs daemons|chown 5 theirtool
chmod 600 mine|chmod 600 theirs|chmod 600 daemons|chmod 600 nobodys|chmod 600 secret|chmod -R go= .|chmod -R go= tree|chmod 700 tree|chmod 600 link|chmod 600 mygroup|chmod g+s mygroup|chmod 644 theirs
chmod -x theirtool|chmod 600 mine theirs|chmod 600 theirs mine|chmod -R u+w tree/in|chmod -R 644 own|chmod -R 600 own/in own|chmod -R 600 odd|chmod -R 644 own || echo x > after|chmod -R 600 odd || echo x > after
touch mine|touch theirs|touch open|touch -d 2020-01-01 open|touch -d 2020-01-01 daemons|touch -d 2020-01-01 nobodys|touch -a open|touch tree/new|touch wide/new|touch -h link|touch -h lost|touch secret|touch new
rm mine|rm -f theirs|rm -f tree/f|rm -rf tree|rm -rf wide|rm -f sticky/f|rm -rf sticky|rm -f wide/f|rm -f nobodys|rm -rf .//tree mine|rmdir tree/in|rmdir empty|rm -rf closed|rm -rf closed mine
mkdir tree/new|mkdir wide/new|mkdir new|truncate -s 0 theirs|truncate -s 0 open|truncate -s 0 mine|truncate -s 0 theirtool|unlink tree/f|unlink theirs
mv theirs new|mv tree/f .|mv mine tree|mv mine theirs|mv tree new|mv tree empty|mv empty tree|mv empty wide|mv wide/f .|mv mine wide|mv sticky/f .|mv mine daemons
cp theirs new|cp mine theirs|cp mine open|cp -p theirs new|cp -p mine open|cp secret new|cp mine tree|cp mine wide|cp -a tree new|cp -r tree new|cp mine mytool|cp -p daemons new|cp -r secret mine empty
ln theirs new|ln open new|ln secret new|ln -s theirs new|ln -sf mine theirs|ln -s mine tree/l|ln daemons new
sed -i s/x/y/ mine|sed -i s/x/y/ theirs|sed -i s/x/y/ daemons|sed -i s/x/y/ tree/f|tee open < mine|tee theirs < mine|shred -u theirs|shred -u mine|install mine theirs|install -o 5000 mine new|install -o 5 mine new|install -m 600 mine tree
tar xf t.tar|tar xf t.tar -C tree|tar xf t.tar -C wide|tar cf new.tar theirs|tar cf new.tar secret|find . -name f -delete|find tree -delete|find wide -type f -delete
echo x > theirs|echo x > open|echo x > tree/new|echo x > mytool|echo x >> secret|dd if=mine of=theirs|dd if=mine of=open
gzip mine|gzip theirs|gzip -k theirs|gzip -f secret|gunzip -f g.gz|xz -f theirs|xz -k mine|zstd -q theirs|bzip2 tree/f|zip z.zip theirs|zip -m z.zip mine|zip -m z.zip theirs|zip z.zip secret|unzip -o -q s.zip|unzip -o -q s.zip -d tree|unzip -o -q s.zip -d wide'''
CASES = re.split(r'(?<!\|)\|(?!\|)', CASES.replace('\n', '|'))
MAKE = '''umask 022; for n in $(seq "$1"); do mkdir -p /work/$n && cd /work/$n && mkdir tree tree/in wide sticky empty closed
for f in mine theirs daemons nobodys secret open mygroup mytool theirtool tree/f tree/in/f wide/f sticky/f closed/f; do echo x > $f; done; ln -s theirs link; tar cf t.tar --owner=5000 mine; gzip -c mine > g.gz; zip -q s.zip mine; touch -d 2024-01-01 *
chmod 777 wide; chmod 1777 sticky; chmod 666 open; chmod 600 secret; chmod 755 mytool theirtool; chmod 700 closed; chown 1 daemons; chown 1000:1000 nobodys; chown :5000 mygroup
chown -Rh 5000:5000 theirs secret open link theirtool tree wide sticky closed; chmod u+s mytool theirtool; ln -s nofile lost; chown -h 1 lost; mkdir -p own/in odd/in; echo x > own/in/f; echo x > odd/f; chown -R :5000 odd; done'''
LOOK = r'''look() { find . -mindepth 1 -printf '%p\t%y %m %U:%G %i %s %T@ %l\n' | sort; }
say() { enable -f /opt/bashowl/bashowl.so bashowl && bashowl on /opt/bashowl/engine.bash; bashowl explain "$1"; echo ==; ( BASHOWL_RAW=1; bashowl explain "$1" ); }; export -f say
n=0; for line; do cd /work/$((++n)) || exit; say "$line"; echo ==; setpriv --reuid 1 --regid 1 --clear-groups bash --norc -c 'say "$1"' x "sudo bash -c ${line@Q}"; echo ==
case $line in *[\<\>]*) echo; echo ==; echo no ;; *) setpriv --reuid 1 --regid 1 --clear-groups bash --norc -c 'say "$1"' x "sudo $line" ;; esac; echo ==; look; echo ==; bash -c "$line" >/dev/null 2>&1 </dev/null; look; echo ====; done'''


def table(text):
    return dict(l.split('\t', 1) for l in text.splitlines() if '\t' in l)


def compare(shown, raw, before, after):
    """'' when the preview was right, 'no' when it declined, or what was wrong."""
    if 'no preview' in shown or raw.startswith('why'):
        return 'no'
    said = collections.defaultdict(set)
    for kind, *names in (l.split('\t') for l in raw.splitlines() if l):
        said[kind] |= {os.path.normpath(x) for x in names}
    norm = lambda d: {os.path.normpath(k): v for k, v in d.items()}
    a, b = norm(before), norm(after)
    gone, new = a.keys() - b.keys(), b.keys() - a.keys()
    shut = {k for k, v in b.items() if v[0] == 'd' and not int(v.split()[1], 8) & 0o100 and not any(x.startswith(k + '/') for x in b)}
    gone -= {x for x in gone if any(x.startswith(k + '/') for k in shut)}  # still there, but root can't look inside any more
    parents = {os.path.dirname(x) or '.' for x in gone | new}
    changed = {k for k in a.keys() & b.keys() if a[k] != b[k] and not (k in parents and a[k].split()[:3] == b[k].split()[:3])}
    told = set().union(*said.values()) - {''}
    real = gone | new | changed
    top = lambda s: {x for x in s if not any(x != y and x.startswith(y + '/') for y in s)}
    missed = {x for x in top(gone) | top(new) | changed if x not in told and not any(x.startswith(t + '/') for t in told - said['chg'])}
    extra = {x for x in told if x in a and x not in real and x not in said.get('warn', ()) and x not in said.get('note', ())}
    return f'missed {missed}, and said {extra} without reason: {shown!r}' if missed or extra else ''


bad = 0
for system in sys.argv[1:] or ['13']:
    images.build(TOOL, f'bashowl-test:{system}')
    for nobody in (False, True):
        with tempfile.TemporaryDirectory() as work:
            os.chmod(work, 0o755)
            run = lambda *a, code, args: subprocess.run([TOOL, 'run', '--rm', '--network', 'none', '--user', '0', *a, '-v', f'{work}:/work:z', '-v', f'{SRC}:/opt/bashowl:ro,z', f'bashowl-test:{system}', 'bash', '--norc', '-c', code, 'x', *args],
                                                        capture_output=True, text=True, errors='replace')
            fewer = [x for kind in ('uid', 'gid') for m in ['0:0:1000'] + ['65534:1000:1'] * nobody for x in (f'--{kind}map', m)]
            try:
                made = run(code=MAKE, args=[str(len(CASES))])
                out = run(*fewer, code=LOOK, args=CASES)
                parts = out.stdout.split('====\n')[:-1]
                if len(parts) != len(CASES):
                    sys.exit(f'The container stopped early: {made.stderr[-500:]} {out.stderr[-500:]}')
                for who, at in (('in root\'s shell', 0), ('behind sudo bash -c', 2), ('behind sudo', 4)):
                    right = declined = 0
                    for line, part in zip(CASES, parts):
                        p = part.split('==\n')
                        if p[at + 1] == 'no\n':
                            continue
                        wrong = compare(p[at], p[at + 1], table(p[6]), table(p[7]))
                        right += not wrong
                        declined += wrong == 'no'
                        if wrong == 'no':
                            '-v' in os.environ.get('SHOW', '') and print(f'  declined {who}: {line}: {p[at].strip()}')
                        elif wrong:
                            bad += 1
                            print(f'  WRONG {who}: {line}: {wrong}')
                    print(f'bashowl-test:{system}, nobody is {"known" if nobody else "unknown"}, {who}: {right} right, {declined} declined')
            finally:
                run(code='rm -rf /work/*', args=[])
sys.exit(bool(bad))
