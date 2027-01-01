"""Types into a real interactive bash, one key at a time, and watches the screen.

    python3 tests/live.py                on this computer
    python3 tests/live.py --image bashowl-test:13    inside a throwaway Debian (podman or docker)
    sudo python3 tests/live.py FOLDER    inside an unpacked Debian system, with chroot

Every run gets a new folder under /tmp. Nothing here deletes files.
With --image the whole test runs in the container, as an ordinary user (with --root as root) and without network. It sees src/ and tests/ and
can't change them. tests/images.py has the names of the images we build ourselves, such as bashowl-test:ubuntu-24.04.
"""

import os, pty, select, signal, time, sys, fcntl, termios, struct, hashlib, subprocess, shutil, tempfile, statistics as st
import images

SRC = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'src')
OWN = {}
# The tools people often have in their bash, and how they are loaded. They are only in the images from tests/Dockerfile.beside.
TOOLS = {
    'bash-completion': '. /usr/share/bash-completion/bash_completion;',
    'fzf': 'for f in /usr/share/{doc/fzf/examples,fzf/shell}/{key-bindings,completion}.bash /{usr/share/bash-completion/completions,etc/bash_completion.d}/fzf; '
    'do [ -r $f ] && . $f; done; unset f; FZF_CTRL_T_COMMAND="ls -d *" FZF_ALT_C_COMMAND="ls -d */";',
    'starship': 'eval "$(starship init bash)";',
    'bash-preexec': '. /opt/tools/bash-preexec.sh; preexec() { echo "$1" >> ~/ran.$$; }; precmd() { echo "- $?" >> ~/ran.$$; };',
}
TOOLS['all four'] = ' '.join(TOOLS.values())
TOOLS['ble.sh'] = '. /usr/local/share/blesh/ble.sh;'
ONE_NAME = 'bashowl() { :; };'  # gives a plain shell the one command that the plugin adds, so that Tab must offer the same


def contain():
    """With --image NAME on the command line: run this same test inside a new container instead, and end as it ends."""
    if '--image' not in sys.argv:
        return
    at = sys.argv.index('--image')
    image = (sys.argv[at + 1 :] or sys.exit('--image needs a name, such as bashowl-test:13'))[0]
    root = not os.getuid()  # a test that root starts goes on as "nobody", as in truth.py
    user, group = (65534, 65534) if root else (os.getuid(), os.getgid())
    if '--root' in sys.argv:  # in there, type into root's own shell
        user = group = 0
    tool = shutil.which('docker' if root else 'podman') or shutil.which('docker') or sys.exit('This needs podman or docker.')
    if not os.path.exists(SRC + '/bashowl.so'):
        sys.exit('Build the plugin first: make')
    here = os.path.dirname(os.path.abspath(__file__))
    images.build(tool, image)
    keep = ['--userns=keep-id'] if tool.endswith('podman') else []
    see = [x for d in (SRC, here) for x in ('-v', f'{d}:/opt/bashowl/{os.path.basename(d)}:ro,z')]
    if '--beside' in sys.argv or sys.argv[0].endswith('beside.py'):  # the same image, plus the tools in TOOLS
        more, base = image.replace('bashowl-test:', 'bashowl-beside:'), f'--build-arg=IMAGE={image}'
        build = [tool, 'build', '-q', '--network=host', base, '-t', more, '-f', here + '/Dockerfile.beside', here]
        if more == image or subprocess.run(build, stdout=subprocess.DEVNULL).returncode:
            sys.exit(f'Could not add the other tools to {image}. It must be a bashowl-test image, and this needs to reach github.com.')
        image = more
    run = [tool, 'run', '--rm', '--init', '--network', 'none', '--user', f'{user}:{group}', *keep, *see, image]
    test = ['python3', '-B', '/opt/bashowl/tests/' + os.path.basename(sys.argv[0]), *[x for x in sys.argv[1:at] + sys.argv[at + 2 :] if x != '--root']]
    sys.exit(subprocess.run(run + test).returncode)


contain()
import pyte  # after contain(), because with --image only the container needs it


def system(deb):
    """The name of the system under test, for the results."""
    lines = open(deb + '/etc/os-release').read().split('\n')
    return next(l.split('=')[1].strip('"') for l in lines if l.startswith('PRETTY_NAME='))


def own(deb=''):
    """The folder of this run, as the shell sees it."""
    if deb not in OWN:
        OWN[deb] = tempfile.mkdtemp(prefix='bashowl-typing-', dir=deb + '/tmp')[len(deb) :]
        os.makedirs(deb + OWN[deb] + '/home')
    return OWN[deb]


class Screen(pyte.Screen):
    def set_margins(s, top=None, bottom=None):
        if top or bottom:
            super().set_margins(top, bottom)
        else:  # "scroll the whole window again", which pyte 0.8.0 ignores
            s.margins = None


class T:
    """A terminal with bash in it. type() presses keys, text() reads the screen."""

    def __init__(
        s,
        cwd,
        deb='',
        plugin=True,
        cols=100,
        rows=26,
        extra='',
        rc=None,
        late='',
        rcsplit=False,
        ps1=r'\[\e[92m\]\W\[\e[0m\] $ ',
    ):
        s.screen = Screen(cols, rows)
        s.screen.write_process_input = s.send  # a program such as fzf asks the terminal where the cursor is
        s.stream = pyte.ByteStream(s.screen)
        lib = '/opt/owl' if deb else SRC
        home = own(deb) + '/home'
        if rc is None:
            f = tempfile.NamedTemporaryFile('w', dir=deb + home, prefix='rc', delete=False)
            rc = f.name[len(deb) :]
            f.write(
                f"PS1='{ps1}'\n{extra.replace('; ',chr(10)) if rcsplit else extra}\n"
                + (f"source {lib}/bashowl.bash\n" if plugin else '')
                + late
                + '\n'
            )
            f.close()
        pid, fd = pty.fork()
        if pid == 0:
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack('HHHH', rows, cols, 0, 0))
            signal.pthread_sigmask(signal.SIG_SETMASK, [])  # podman --init blocks Ctrl-Z for everything it starts, and a real terminal doesn't
            os.environ.clear()
            os.environ.update(
                PATH='/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
                TERM='xterm-256color',
                HOME=home,
                LANG='C.UTF-8',
                V='notes.txt',
                USER='tester',
            )
            if deb:
                os.chroot(deb)
            os.chdir(cwd)
            os.execvp('bash', ['bash'] + (['--rcfile', rc] if rc else ['--norc']) + ['-i'])
        s.fd = fd
        s.pid = pid
        s.pump(0.7)

    def read(s):
        s.stream.feed(os.read(s.fd, 65536))

    def pump(s, t):
        end = time.time() + t
        while True:
            left = end - time.time()
            if left <= 0:
                return
            r, _, _ = select.select([s.fd], [], [], left)
            if r:
                try:
                    s.read()
                except OSError:
                    return

    def send(s, x):
        os.write(s.fd, x.encode())

    def type(s, x, gap=0.01):
        for ch in x:
            s.send(ch)
            s.pump(gap)

    def lines(s):
        return [l.rstrip() for l in s.screen.display]

    def text(s):
        return '\n'.join(s.lines()).rstrip()

    def wait(s, f, lim=3):
        t = time.perf_counter()
        while time.perf_counter() - t < lim:
            if f(s.text()):
                return (time.perf_counter() - t) * 1000
            r, _, _ = select.select([s.fd], [], [], 0.002)
            if r:
                s.read()
        return None

    def rest(s, lim=5):
        """Waits until bash sleeps and everything it wrote is read. On a busy computer that takes longer than any fixed pause.
        Right after a key bash may still sleep, because the key hasn't reached it yet, so pump() for a moment first."""
        end = time.time() + lim
        while time.time() < end:
            with open(f'/proc/{s.pid}/stat') as f:
                asleep = f.read().rpartition(')')[2].split()[0] == 'S'
            if asleep and not select.select([s.fd], [], [], 0)[0]:
                return
            s.pump(0.005)

    def clear(s):
        s.send('\x05\x15')
        s.pump(0.08)

    def close(s):
        try:
            os.kill(s.pid, 9)  # before the terminal goes, or bash has time to run an EXIT trap
            os.waitpid(s.pid, 0)
        except Exception:
            pass
        try:
            os.close(s.fd)
        except OSError:
            pass


def compare(a, b, rows=40):
    """Are the line and the cursor the same in both? Also returns the rows below them in b.

    When plain bash fills the whole window, a preview of up to seven rows has scrolled b that much further."""
    L = a.lines()
    while L and not L[-1]:
        L.pop()
    n = max(len(L), a.screen.cursor.y + 1)
    L, M = a.lines()[:n], b.lines()
    p, q = a.screen.cursor, b.screen.cursor
    for up in range(8 if n == rows else 1):
        if M[: n - up] == L[up:] and (p.x, p.y - up) == (q.x, q.y):
            return True, [x for x in M[n - up :] if x], n
    return False, [], n


def install(deb):
    if deb:
        os.makedirs(deb + '/opt/owl', exist_ok=True)
        for f in ('bashowl.so', 'engine.bash', 'commands.txt', 'bashowl.bash'):
            shutil.copy(f'{SRC}/{f}', deb + '/opt/owl')
        shutil.copytree(SRC + '/rules', deb + '/opt/owl/rules', dirs_exist_ok=True)


def setup(deb):
    install(deb)
    D = tempfile.mkdtemp(dir=deb + own(deb)) + '/project'
    os.makedirs(D + '/build/tmp')
    os.makedirs(D + '/src')
    for n, b in dict(
        [
            ('app.log', 820),
            ('error.log', 4100),
            ('old.log', 96000),
            ('draft.txt', 400),
            ('notes.txt', 5200),
            ('src/main.c', 900),
            ('build/a.o', 12000),
            ('build/b.o', 34000),
        ]
    ).items():
        open(f'{D}/{n}', 'w').write(('line of text\n' * (b // 13 + 1))[:b])
    open(D + '/app.conf', 'w').write('port=80\nhost=foo\npath=/srv/foo\n')
    return D


if __name__ == '__main__':
    deb = sys.argv[1] if len(sys.argv) > 1 else ''
    D = setup(deb)
    C = D[len(deb) :]
    name = system(deb)
    bad = []  # what went wrong; the test fails if anything did
    sig = lambda: hashlib.md5(
        b''.join(
            p.encode() + (open(p, 'rb').read() if os.path.isfile(p) else b'')
            for p in sorted(os.path.join(r, f) for r, ds, fs in os.walk(D) for f in ds + fs)
        )
    ).hexdigest()
    before = sig()

    def typing(plugin):
        t = T(C, deb, plugin)
        ls = []
        for c in [
            "cp -r build src/main.c notes.txt new",
            "mv draft.txt notes.txt",
            "chmod -R 644 build src",
            "sed -i 's/foo/bar/' app.conf",
        ]:
            for i in range(1, len(c) + 1):
                t.send(c[i - 1])
                want = ('project $ ' + c[:i]).rstrip()
                ms = t.wait(lambda x: any(l.startswith(want) for l in x.split('\n')) or c[i - 1] == ' ', 1)
                ls.append(ms or 1000)
                t.pump(0.012)
            t.clear()
        t.close()
        ls.sort()
        return st.median(ls), ls[int(len(ls) * 0.95)]

    print(
        name,
        '| key to screen, ms (median, 95th): without %.1f %.1f | with %.1f %.1f' % (typing(False) + typing(True)),
    )
    t = T(C, deb)
    lat = []
    cases = [
        ('cp *.log build', 'creates 3 files'),
        ('cp -r build new', 'creates 2 files and 2 folders'),
        ('mv draft.txt notes.txt', 'overwrites 1 file'),
        ("chmod 600 *.log", 'changes permissions on 3 files'),
        ('touch draft.txt', 'changes the time of 1 file'),
        ('mkdir -p x/y', 'creates 2 folders'),
        ('truncate -s 0 notes.txt', 'empties 1 file'),
        ("sed -i 's/foo/bar/' app.conf", 'changes 2 lines'),
        ('echo hi | tee notes.txt', 'overwrites 1 file'),
        ('echo hi > notes.txt', 'overwrites 1 file'),
        ('mv *.zip build', 'nothing matches'),
        ('mv -b draft.txt notes.txt', 'keeps the old notes.txt as notes.txt~'),
        ('ln -s notes.txt new', 'new leads to notes.txt'),
        ('install -D notes.txt a/b/c', 'creates 1 file and 2 folders'),
        ('shred -u notes.txt', 'deletes 1 file'),
        ('unlink notes.txt', 'deletes 1 file'),
        ('gzip notes.txt', 'creates 1 file: notes.txt.gz'),
        ('zip new notes.txt', 'creates 1 file: new.zip'),
        ('rmdir build', 'build is not empty'),
        ('cp $(ls) x', 'no preview'),
    ]
    for c, w in cases * 3:
        t.type(c[:-1])
        t.pump(0.15)
        t.send(c[-1])
        ms = t.wait(lambda x: w in x)
        lat.append(ms)
        t.clear()
        if ms is None:
            bad.append(c)
            print('NOT SHOWN', c, '|', t.text())
    lat = sorted(x for x in lat if x)
    print(
        name,
        '| last key to preview, ms: median %.0f, slowest %.0f, shown %d/%d'
        % (st.median(lat), lat[-1], len(lat), len(cases) * 3),
    )
    nasty = [
        "cp $(touch pwned) x",
        "cp `touch pwned` x",
        "cp \"$(touch pwned)\" x",
        "cp a \"`touch pwned`\"",
        "sed -i 's/x/y/w pwned' app.conf",
        "sed -i '1e touch pwned' app.conf",
        "find . -exec touch pwned \\;",
        "find . -fprint pwned",
        "find . -name \"$(touch pwned)\"",
        "mv ${x:=$(touch pwned)} y",
        "mv ${x:=pwned} y",
        "cp <(touch pwned) x",
        "ln -s $(touch pwned) x",
        "install -s --strip-program='touch pwned' app.conf x",
        "cp --suffix=$(touch pwned) -b a x",
        "rmdir `touch pwned`",
        "shred -n $(touch pwned) a",
        "zip -T -TT 'touch pwned;' new app.conf",
        "zip new $(touch pwned)",
        "unzip `touch pwned`",
        "gzip ${x:=$(touch pwned)}",
        "xz --suffix=$(touch pwned) app.conf",
        "cp >(touch pwned) x",
        "mv a b; touch pwned",
        "cd src && touch pwned",
        "mv a[$(touch pwned)] b",
        "mv $a[$(touch pwned)] b",
        "mv ${a[$(touch pwned)]} b",
        "mv ${!a@P} b",
        "mv a b & touch pwned",
        "mv a b || touch pwned",
        "> pwned",
        "echo hi > pwned",
        "echo hi > $(touch pwned)",
        "cat app.log > notes.txt",
        "mv notes.txt pwned",
        "cp notes.txt pwned",
        "tar cf pwned .",
        "chmod -R 000 .",
        "dd if=/dev/zero of=pwned",
        "mv $[$(touch pwned)] b",
        "mv $((a[$(touch pwned)])) b",
        "cp {1..99999999} b",
        "mv 'unfinished",
        "mv \\",
        "mv \"unfinished $(touch pwned)",
        "touch pwned",
        "kill -9 $$",
        "cp a b\\; touch pwned",
        "mv [a=$(touch pwned)]=1 b",
        "x=1 mv a b",
        "!touch",
        "mv !! b",
    ]
    for c in nasty:
        t.type(c, 0.004)
        t.pump(0.12)
        t.clear()
    changed, alive = sig() != before, t.wait(lambda x: 'project $' in x) is not None
    bad += ['files changed'] * changed + ['the shell died'] * (not alive)
    print(
        name,
        '| commands typed but never entered:',
        len(nasty),
        '| files changed:',
        changed,
        '| shell still alive:',
        alive,
    )
    ok = []
    t.type('mv draft.txt notes.txt')
    t.pump(0.2)
    ok.append(('shown', 'overwrites 1 file' in t.text()))
    t.send('\x03')
    t.pump(0.2)
    ok.append(('gone after Ctrl-C', 'overwrites' not in t.text()))
    t.send('\x0c')
    t.pump(0.1)
    t.type('mv old.log older.log')
    t.pump(0.2)
    a = 'moves old.log to older.log' in t.text()
    t.send('\r')
    t.pump(0.3)
    ok.append(
        (
            'shown, then gone after Enter, and the command ran',
            a and 'moves' not in t.text() and os.path.exists(D + '/older.log') and not os.path.exists(D + '/old.log'),
        )
    )
    t.type('echo one two')
    t.pump(0.1)
    t.send('\r')
    t.pump(0.2)
    ok.append(
        (
            'normal command output is clean',
            'one two' in t.lines() and t.lines()[t.lines().index('one two') + 1] == 'project $',
        )
    )
    t.type('mv app')
    for _ in range(3):
        t.send('\t')
        t.pump(0.2)
    x = t.text()
    ok.append(('Tab list still readable', 'app.conf  app.log' in x))
    t.type('l')
    t.send('\t')
    t.pump(0.2)
    t.type('new.log')
    t.pump(0.2)
    ok.append(('Tab completes and preview follows', 'moves app.log to new.log' in t.text()))
    t.clear()
    t.send('\x12')
    t.pump(0.1)
    t.type('echo o')
    t.pump(0.2)
    ok.append(('Ctrl-R search works', "echo one two" in t.text()))
    t.send('\x07')
    t.pump(0.1)
    t.clear()
    t.send('\x1b[A')
    t.pump(0.2)
    t.send('\x1b[A')
    t.pump(0.2)
    ok.append(
        (
            'up arrow brings back the mv and previews it',
            'mv old.log older.log' in t.text() and 'old.log does not exist' in t.text(),
        )
    )
    t.clear()
    t.type('for x in 1 2; do')
    t.send('\r')
    t.pump(0.1)
    t.type('mv app.log x')
    t.pump(0.2)
    ok.append(('quiet on the second line of a loop', 'moves' not in t.text()))
    t.send('\x03')
    t.pump(0.1)
    t.send('\x0c')
    t.pump(0.1)
    t.type('read -e -p "name? " z')
    t.send('\r')
    t.pump(0.1)
    t.type('mv app.log x')
    t.pump(0.2)
    ok.append(('quiet inside read -e', 'moves' not in t.text()))
    t.send('\r')
    t.pump(0.1)
    t.send('\x0c')
    t.pump(0.1)
    t.type("alias zap='chmod 777'")
    t.send('\r')
    t.pump(0.1)
    t.type('zap app.log')
    t.pump(0.2)
    ok.append(('sees through aliases', '777 lets every user' in t.text()))
    t.clear()
    below = lambda: [x for x in t.lines()[1:] if x]
    for what, keys, want in (
        ('a name that is not finished shows nothing', 'no-such-to', []),
        ('once it is, a line says that there is no preview', 'ol x', ["  bashowl doesn't know no-such-tool, so it can't say what this does"]),
        ('a whole command shows its line before the space', 'reboot', ['  no preview for reboot yet']),
        ('the same behind sudo, which never runs', 'sudo apt remove vim', ['  no preview for apt yet']),
        ('a script', './install.sh', []),  # it isn't there, so this may still grow
        ('a script with words after it', './install.sh --now', ["  runs ./install.sh, and bashowl can't look inside"]),
        ('ls stays silent', 'ls -la', []),
    ):
        if not what.startswith('once'):
            t.clear()
            t.send('\x0c')
            t.pump(0.1)
        t.type(keys)
        t.pump(0.25)
        ok.append((what, below() == want))
    t.clear()
    long = 'cp app.log ' + '/'.join(['averyveryverylongfoldername'] * 6)
    t.type(long, 0.004)
    t.pump(0.2)
    ok.append(('long line that wraps', 'there is no folder' in t.text()))
    t.clear()
    t.send('\x0c')
    t.pump(0.1)
    for _ in range(30):
        t.send('\r')
        t.pump(0.02)
    t.type('mv draft.txt notes.txt')
    t.pump(0.25)
    l = [x for x in t.lines() if x]
    ok.append(
        (
            'works on the last row of the window',
            l[-3].startswith('project $ mv') and 'moves' in l[-2] and 'overwrites' in l[-1],
        )
    )
    t.send('\x1b[D' * 4)
    t.pump(0.2)
    l = [x for x in t.lines() if x]
    ok.append(
        (
            'moving left keeps it tidy',
            l[-3].startswith('project $ mv')
            and 'overwrites' in l[-1]
            and t.screen.cursor.x == len('project $ mv draft.txt notes.txt') - 4,
        )
    )
    t.clear()
    t.type('bashowl off')
    t.send('\r')
    t.pump(0.1)
    t.type('mv app.log x')
    t.pump(0.2)
    ok.append(('bashowl off', "moves" not in t.text()))
    t.clear()
    t.type('bashowl on')
    t.send('\r')
    t.pump(0.1)
    open(D + '/bad\x1b[31mname.log', 'w').write('x')
    t.send('\x0c')
    t.pump(0.1)
    t.type('chmod 600 bad*')
    t.pump(0.2)
    ok.append(('control codes in a file name are made harmless', 'bad?[31mname.log' in t.text()))
    t.clear()
    kids = subprocess.run(['ps', '--ppid', str(t.pid), '-o', 'stat='], capture_output=True, text=True).stdout.split()
    ok.append(('no leftover processes', not kids))
    t.send('\x0c')
    t.pump(0.1)
    t.type('mv draft.txt notes.txt')
    t.pump(0.2)
    fcntl.ioctl(t.fd, termios.TIOCSWINSZ, struct.pack('HHHH', 26, 60, 0, 0))
    t.screen.resize(26, 60)
    os.kill(t.pid, 28)
    t.pump(0.4)
    ok.append(
        (
            'survives a resized window',
            t.text().count('overwrites 1 file') == 1 and t.lines()[0] == 'project $ mv draft.txt notes.txt',
        )
    )
    t.clear()
    p = T(C, deb, False)
    p.type('mv app')
    for _ in range(3):
        p.send('\t')
        p.pump(0.2)
    q = T(C, deb, True)
    q.type('mv app')
    for _ in range(3):
        q.send('\t')
        q.pump(0.2)
    ok.append(('Tab list looks the same as in a plain shell', p.lines()[:3] == q.lines()[:3]))
    p.close()
    q.close()
    p = T(C, deb, False, extra=ONE_NAME)
    q = T(C, deb, True)
    for x in (p, q):
        x.send('\t\t')
        x.wait(lambda s: 'possibilities' in s)
    ok.append(
        (
            'Tab offers one more command, bashowl, and nothing else',
            'possibilities' in p.text() and p.text() == q.text(),
        )
    )
    p.close()
    q.close()
    q = T(C, deb, True)
    q.type("set | grep -aic '^_*owl\\|^bashowl'")
    q.send('\r')
    q.pump(0.3)
    ok.append(('leaves no functions or variables in your shell', '0' in q.lines()))
    q.close()
    t.close()
    print(name, '|', sum(b for _, b in ok), 'of', len(ok), 'everyday checks pass', [a for a, b in ok if not b])
    bad += [a for a, b in ok if not b]
    B = os.path.dirname(D) + '/big'
    os.makedirs(B)
    subprocess.run(
        "mkdir -p many && cd many && for i in $(seq 200); do mkdir $i; (cd $i; seq 500 | xargs touch); done",
        shell=True,
        cwd=B,
    )
    t = T(B[len(deb) :], deb, ps1='$ ')
    t.type('chmod -R 700 man')
    t.pump(0.1)
    t.send('y')
    ms = t.wait(lambda x: 'permissions' in x, 8)
    print(
        name,
        '| folder with 100,000 files: preview after %.0f ms:' % (ms or -1),
        [l for l in t.lines() if 'permissions' in l],
    )
    t.close()
    sys.exit(bool(bad) or ms is None)
