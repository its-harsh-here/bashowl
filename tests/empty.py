"""Does the warning "$x is empty here" work with rm?

Every line is typed into a real bash in a new container, where bashowl is loaded from the startup file. The rows on the
screen must be the expected ones. Then the test presses Enter, and looks at what is really gone.

    python3 tests/empty.py                          Debian, Ubuntu and Fedora (needs podman or docker, and pyte)
    python3 tests/empty.py debian:13                one system

These commands delete whole systems, so nothing of this computer is inside the containers: the plugin is copied in, not
shared, and there is no network.
"""

import concurrent.futures, fcntl, os, pty, re, shutil, struct, subprocess, sys, termios
import pyte
import images
from live import SRC, T

TOOL = shutil.which('docker' if not os.getuid() else 'podman') or shutil.which('docker') or sys.exit('This needs podman or docker.')
EMPTY, ALL, REFUSED = '$x is empty here', 'this is your entire system', 'rm refuses to delete / itself'
NOT_YOURS = 'no preview: you may not change what is in /'
WHOLE = [EMPTY, 'includes top-level system folders: /boot', 'deletes at least ']
FILES = 'a.log build theirs'  # all in /home/me, except "theirs", which is /srv/theirs and belongs to root

# What is typed, the rows (how each one starts), and what is left of FILES afterwards. x is not set and y is set to nothing.
BOTH = [
    ('rm -rf $x/', [EMPTY, ALL, REFUSED], FILES),
    ('rm -rf "$x"/', [EMPTY, ALL, REFUSED], FILES),
    ('rm -rf ${y}/', ['$y is empty here', ALL, REFUSED], FILES),
    ('rm $x/', [EMPTY, ALL, '/ is a folder, so rm skips it without -r'], FILES),
    ('rm -rf $x/ && rm a.log', [EMPTY, ALL, REFUSED, 'so the part after && will not run'], FILES),
    ('rm -rf $x/ || rm a.log', [EMPTY, ALL, 'deletes 1 file (2 B): a.log', REFUSED, 'each part is judged'], 'build theirs'),
    ('rm -rf --no-preserve-root --preserve-root $x/', [EMPTY, ALL, REFUSED], FILES),
    ('rm -r build$x', [EMPTY, 'deletes 1 file and 1 folder (2 B): build  build/a.o'], 'a.log theirs'),
    ('rm "$x"', ['an empty name does not exist'], FILES),
    ('rm -rf $x', [], FILES),
    ("rm -rf '$x/'", [], FILES),
    ('cd build && cd $x && rm -rf *', [EMPTY, 'deletes 2 files and 1 folder (4 B): a.log  build  build/a.o'], 'theirs'),
    ('x=build rm -rf $x/', [EMPTY, ALL, REFUSED], FILES),
    (': ${x:=build}; rm -rf $x/', ['no preview: an earlier part of this line sets a variable first'], 'a.log theirs'),
    ('printf -v x build; rm -rf $x/', ['no preview: an earlier part of this line sets a variable first'], 'a.log theirs'),
]
CASES = {
    'me': BOTH
    + [
        ('rm -rf $x/*', [EMPTY, NOT_YOURS], 'theirs'),
        ('rm -rf --no-preserve-root $x/', [EMPTY, NOT_YOURS], 'theirs'),
        ('rm -rf --no-preserve-root a.log $x/', [EMPTY, NOT_YOURS], 'theirs'),
        ('rm -rf $x/srv', [EMPTY, NOT_YOURS], FILES),
    ],
    'root': BOTH
    + [
        ('rm -rf $x/*', WHOLE, ''),
        ('rm -rf $x/* $(ls)', [EMPTY, 'no preview: $(ls) is only known once it runs'], ''),
        ('rm -rf --no-preserve-root $x/', [EMPTY, ALL, 'deletes at least '], ''),
        ('rm -rf --no-preserve-root a.log $x/', [EMPTY, ALL, 'deletes at least '], ''),
        ('rm -r $x/srv', [EMPTY, 'includes top-level system folders: /srv', 'deletes 1 file and 1 folder'], 'a.log build'),
    ],
}

# left prints its answer in two pieces. On a busy computer that happens by itself, so the test has to wait for the whole line.
START = r"""
useradd -m me; mkdir /home/me/build; echo 1 > /home/me/a.log; echo 2 > /home/me/build/a.o; echo 3 > /srv/theirs
cat > /home/me/.bashrc <<'RC'
PS1='> '; unset x; y=
left() { local f l=; for f in /home/me/a.log /home/me/build /srv/theirs; do [[ -e $f ]] && l+=" ${f##*/}"; done; printf left:; read -rt 0.2; echo "$l."; }
source /opt/bashowl/bashowl.bash
RC
chown -R me /home/me; cd /home/me; export HOME=/home/me
if [ "$1" = root ]; then exec bash -i; fi
exec setpriv --reuid me --regid me --clear-groups bash -i
"""


class Box(T):
    """The terminal from live.py, with a new container in it."""

    def __init__(s, image, user, start=START):
        s.screen = pyte.Screen(130, 40)
        s.stream = pyte.ByteStream(s.screen)
        make = [TOOL, 'create', '-it', '--rm', '--network', 'none', image, 'bash', '-c', start, 'x', user]
        s.box = subprocess.run(make, check=True, capture_output=True, text=True).stdout.strip()
        subprocess.run([TOOL, 'cp', SRC, s.box + ':/opt/bashowl'], check=True, capture_output=True)
        s.pid, s.fd = pty.fork()
        if s.pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', 40, 130, 0, 0))
            os.execv(TOOL, [TOOL, 'start', '-ai', s.box])

    def close(s):
        subprocess.run([TOOL, 'rm', '-f', s.box], capture_output=True)
        super().close()


def rows(t, line):
    """What is on the screen below the typed line. None while the line itself isn't there."""
    l = t.text().split('\n')
    return [x.strip() for x in l[l.index('> ' + line) + 1 :]] if '> ' + line in l else None


def one(image, user, line, want, stays):
    if 'fedora' in image:  # it has one more folder there, before the others
        want = [w.replace('folders: /boot', 'folders: /afs /boot') for w in want]
    t = Box(image, user)
    try:
        if t.wait(lambda x: x.endswith('>'), 20) is None:
            return 'bash did not start: ' + t.text()
        t.type(line)
        same = lambda _: (r := rows(t, line)) is not None and len(r) == len(want) and all(map(str.startswith, r, want))
        t.wait(same, 8)
        t.pump(0.3)
        if not same(''):
            return f'expected {want}\n      on screen {rows(t, line)}'
        t.send('\r')
        t.type('left\r')
        answer = lambda x: re.search(r'left:(.*)\.\n', x)  # the next line has begun, so all of it is there
        if t.wait(answer, 60) is None:
            return 'no answer after Enter: ' + t.text()[-300:]
        left = answer(t.text())[1].strip()
        return '' if left == stays else f'really left: "{left}", expected "{stays}"'
    finally:
        t.close()


if __name__ == '__main__':
    bad = 0
    with concurrent.futures.ProcessPoolExecutor(4) as pool:
        for image in sys.argv[1:] or [f'bashowl-test:{v}' for v in images.DEBIAN + images.OTHERS]:
            images.build(TOOL, image)
            todo = [(u, *c) for u, cases in CASES.items() for c in cases]
            done = list(zip(todo, pool.map(one, [image] * len(todo), *zip(*todo))))
            miss = [d for d in done if d[1]]
            bad += len(miss)
            print(f'{image}: {len(done) - len(miss)} of {len(done)} lines with an empty variable show the right rows and do what they say')
            for (u, line, *_), what in miss:
                print(f'  WRONG as {u}: {line}\n      {what}')
    sys.exit(bool(bad))
