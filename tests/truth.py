#!/usr/bin/env python3
"""Does the preview tell the truth?

Makes up random commands in scratch folders, asks for the preview, really runs each command there, and compares.

    python3 tests/truth.py 1000                                       on this computer, without commands that delete files
    python3 tests/truth.py 1000 --image bashowl-test:13               inside a throwaway container (podman or docker)
    python3 tests/truth.py 1000 --image bashowl-test:13 --removals    also rm, find -delete and git clean

bashowl-test:12, :13 and :testing are Debian with git and sudo, and there are :ubuntu-22.04, :ubuntu-24.04 and :fedora.
They are built here from tests/Dockerfile, which needs the network the first time. Any other image with bash works too, but without git in it the git commands are left out.

Commands that delete files run only inside a container. With --removals the examples in src/rules/ are run there too: each must show the
rows that stand under it, and do what they say. The container has no network, and it can see nothing of this
computer except one new folder under /tmp and the plugin, which it cannot change.
"""

import argparse, atexit, collections, concurrent.futures, functools, hashlib, inspect, json, os, random, re, shlex, shutil, stat, subprocess, sys, tempfile, time
import fakes, images, rules

ap = argparse.ArgumentParser(formatter_class=argparse.RawDescriptionHelpFormatter, description=__doc__)
ap.add_argument('count', type=int)
ap.add_argument('--seed', type=int, default=random.randrange(10**6))
ap.add_argument('--image', default='')
ap.add_argument('--removals', action='store_true')
ap.add_argument('--only', default='', help='only these commands, as in chmod,chown')
ap.add_argument('--made-up', action='store_true', help='only random commands, without the fixed list of old mistakes')
ap.add_argument('--wrapped', action='store_true', help='put sudo, su -c, bash -c and the like before every command')
ap.add_argument('--root', action='store_true', help="type everything in root's shell, in a container")
ap.add_argument('--declined', action='store_true', help='print the commands that get no preview, and why')
ap.add_argument('--match', default='', help='make up as many commands, but run only those with this text, as one that went wrong with that --seed')
ap.add_argument('--show', type=int, default=12, help='how many misses to print')
A = ap.parse_args()
if A.root and not A.image.startswith('bashowl-test:'):
    sys.exit('--root needs --image bashowl-test:NAME, because nothing may run as root on this computer.')
R = random.Random(A.seed)
SRC = PLUGIN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'src')
if A.removals and not A.image:
    sys.exit('Commands that delete files run only inside a container. Add, for example: --image bashowl-test:13')
if not os.path.exists(SRC + '/bashowl.so'):
    sys.exit('Build the plugin first: make')
TOPS = {n: rules.read(n) for n in rules.names()} if A.removals else {}  # read now, because nobody may not be allowed to later
TOP = tempfile.mkdtemp(prefix='bashowl-')
INSIDE = []
ROOT = not os.getuid()  # root never meets a permission problem, so a test that root starts goes on as "nobody"
USER, GROUP = (65534, 65534) if ROOT else (os.getuid(), os.getgid())
OURS = A.image.startswith('bashowl-test:')
BOOT = OURS and A.image.endswith('-run0')  # systemd runs in this one, because run0 asks it to start the command
if A.image:
    tool = (
        shutil.which('docker' if ROOT or BOOT else 'podman')  # systemd starts more surely in docker
        or shutil.which('podman' if BOOT else 'docker')
        or sys.exit('This needs podman or docker. On Debian, as an ordinary user: sudo apt install podman')
    )
    name = os.path.basename(TOP).lower().replace('_', '-')
    PLUGIN = '/opt/bashowl'
    images.build(tool, A.image)
    keep = ['--userns=keep-id'] if tool.endswith('podman') else []
    more, start = images.booted(tool) if BOOT else ([], ['sleep', 'infinity'])
    subprocess.run(
        [
            tool,
            'run',
            '-d',
            '--rm',
            '--name',
            name,
            '--network',
            'none',
            '--hostname',
            'localhost',  # sudo complains about a name it can't look up
            *(['--user', '0'] if BOOT else ['--user', f'{USER}:{GROUP}']),
            '--group-add',  # a second group, which chgrp may give files to
            '100',
            *keep,
            *more,
            '-v',
            f'{TOP}:{TOP}:z',
            '-v',
            f'{SRC}:{PLUGIN}:ro,z',
            A.image,
            *start,
        ],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    atexit.register(subprocess.run, [tool, 'kill', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    INSIDE = [tool, 'exec', name]
    if BOOT:
        INSIDE = [tool, 'exec', '--user', f'{USER}:{GROUP}', name]
        for _ in range(60):
            if subprocess.run([tool, 'exec', name, 'systemctl', 'is-system-running'], capture_output=True, text=True).stdout.strip() in ('running', 'degraded'):
                break
            time.sleep(0.5)
    if OURS and subprocess.run([*INSIDE, 'sudo', 'true'], stdin=subprocess.DEVNULL).returncode:
        sys.exit(f'An ordinary user cannot use sudo in {A.image}.')
    if OURS:  # pkexec asks these two. systemd has started the first one already
        start = 'mkdir -p /run/dbus && dbus-daemon --system --fork && for p in /usr/lib/polkit-1/polkitd /usr/libexec/polkitd; do [ ! -x $p ] || exec $p --no-debug; done'
        if not BOOT:
            subprocess.run([tool, 'exec', '-d', '--user', '0', name, 'sh', '-c', start], check=True)
        for how in (*(['run0 true'] * BOOT), 'doas true', "su -c true", 'for i in 1 2 3 4 5 6 7 8 9; do pkexec true && break; sleep 1; done; pkexec true'):
            ran = subprocess.run([*INSIDE, 'bash', '-c', how + ' || exit 1; true'], stdin=subprocess.DEVNULL, capture_output=True, text=True)
            if ran.returncode:
                sys.exit(f'An ordinary user cannot use {how.split()[-2]} in {A.image}: {ran.stderr.strip()}')
if ROOT:
    if not INSIDE:
        PLUGIN = shutil.copytree(SRC, TOP + '/plugin')  # nobody may not be allowed to look inside root's folders
    os.chown(TOP, USER, GROUP)
    socket = '/var/run/docker.sock'
    os.setgroups([os.stat(socket).st_gid] if INSIDE and os.path.exists(socket) else [100])
    os.setgid(GROUP)
    os.setuid(USER)
    os.environ['HOME'] = TOP
    os.chdir(TOP)
GIT = (
    shutil.which('git')
    and not subprocess.run(INSIDE + ['sh', '-c', 'command -v git'], capture_output=True).returncode
)
# Which of these are there? A small image may lack them
THERE = subprocess.run(INSIDE + ['sh', '-c', 'for x in gzip gunzip uncompress bzip2 bunzip2 xz unxz lzma unlzma zstd unzstd zstdmt zip unzip; do command -v $x >/dev/null && echo $x; done'], capture_output=True, text=True).stdout.split()
VERSION = subprocess.run(INSIDE + ['cp', '--version'], capture_output=True, text=True).stdout.split('\n')[0].split(' ')[-1]
if OURS and not GIT:
    sys.exit('This needs git, on this computer and in the image.')

found = subprocess.run([*INSIDE, 'bash', '-c', 'for n; do type -P "$n" > /dev/null && echo "$n"; done; grep -qs keep-cwd "$(type -P pkexec)" && echo keep; true', 'x', *fakes.NAMES], capture_output=True, text=True).stdout.split()
fakes.make(TOP, [n for n in found if n != 'keep'], 'keep' in found)

F = [
    'a.log',
    'b.log',
    'app.log',
    'notes.txt',
    'draft.txt',
    'my file.txt',
    'data 1.csv',
    '.env',
    'x[1].txt',
    '-odd',
    '-dir/x',
    'über.txt',
    'run.sh',
]
S = [
    'src/main.c',
    'src/util.c',
    'src/inc/a.h',
    'src/a.log',
    'build/out.o',
    'build/main.o',
    'build/tmp/t1',
    'build/a.log',
    'docs/notes.txt',
    'docs/img/logo.png',
]
LOCKED = []


def age(d, full):  # every file gets a time of its own, for -u. In a full folder a.log is the oldest, and the rest follow in the order of F and S
    order = [f'{d}/{p}' for p in F + S]
    for p in [os.path.join(w, n) for w, _, names in sorted(os.walk(d)) for n in sorted(names)]:
        t = (order.index(p) if p in order else 99) if full else R.randrange(40)
        os.utime(p, ns=((10**9 + t) * 10**9,) * 2, follow_symlinks=False)


def tree(d, full=False):  # full: every file is there and nothing is locked, for the lines in KNOWN
    os.makedirs(d)
    for p in F + S:
        if full or R.random() < 0.72:
            q = os.path.join(d, p)
            os.makedirs(os.path.dirname(q), exist_ok=True)
            with open(q, 'w') as f:
                f.write(
                    ''.join(
                        f"{R.choice(['host','port','name','path','foo'])}={R.randrange(10**6)}\n"
                        for _ in range(R.randrange(1, 40))
                    )
                )
    if full:
        os.makedirs(d + '/empty/inside')
        os.symlink('notes.txt', d + '/link.txt')
        os.symlink('src', d + '/link')
        os.symlink('link.txt', d + '/chain')
        os.link(d + '/b.log', d + '/hard.log')
        os.makedirs(d + '/-dir/in')
        os.makedirs(d + '/other/docs')  # other has the names that are also outside, as other files, folders and links
        for p in ('other/docs/new.txt', 'other/a.log', 'other/build'):
            open(f'{d}/{p}', 'w').close()
        for p in ('src', 'empty', 'b.log', 'link'):
            os.symlink('../' + p, f'{d}/other/{p}')
        os.symlink('nowhere', d + '/lost')  # links that lead nowhere
        os.symlink('no/where', d + '/other/lost')
        os.makedirs(d + '/kept/draft.txt~')  # backups that are already there
        for p in ('a.log', 'a.log~', 'b.log', 'b.log.~9~', 'b.log.~2~', 'draft.txt'):
            with open(f'{d}/kept/{p}', 'w') as f:
                f.write(f'kept {p}\n')
        age(d, full)
        os.close(os.open(d + '/closed', os.O_CREAT, 0))
        return
    if R.random() < 0.3:
        os.makedirs(d + '/empty')
    for p, m in (
        (R.choice(F + S), R.choice([0o444, 0o444, 0o000])),
        (R.choice(['src', 'build', 'docs', 'src/inc', 'build/tmp']), R.choice([0o555, 0o555, 0o500])),
    ):
        q = os.path.join(d, p)
        (
            LOCKED.append((q, m)) if R.random() < 0.25 and os.path.exists(q) else None
        )  # some things are read-only, as in real life
    for name, to in (('link.txt', 'notes.txt'), ('link', 'src'), ('chain', 'link.txt')):
        if R.random() < 0.4 and os.path.lexists(f'{d}/{to}'):
            os.symlink(to, f'{d}/{name}')
    if R.random() < 0.3:
        os.symlink('nowhere', d + '/lost')
    if R.random() < 0.3 and os.path.exists(d + '/b.log'):
        os.link(d + '/b.log', d + '/hard.log')
    if R.random() < 0.3:  # the names from outside again, as other files, folders and links
        os.makedirs(d + '/other/docs')
        for p in ('docs/new.txt', 'a.log', R.choice(['build', 'notes.txt'])):
            with open(f'{d}/other/{p}', 'w') as f:
                f.write(f'other {p}\n')
        os.symlink('../src', d + '/other/src')
        os.symlink('no/where', d + '/other/lost')
    for p in ('a.log~', 'a.log.~1~', 'docs/a.log~', 'docs/a.log.~9~', 'src/a.log.x', 'build/b.log.~2~'):  # backups that are already there
        if R.random() < 0.15 and os.path.isdir(os.path.dirname(f'{d}/{p}')):
            with open(f'{d}/{p}', 'w') as f:
                f.write(f'kept {R.randrange(10**6)}\n')
    age(d, full)


def snap(d):  # type, content, mode, owner, group and size of everything
    o = {}

    def look(p, k):
        st = os.lstat(p)
        m = st.st_mode
        keep = m & 0o7777
        own = (st.st_uid, st.st_gid, st.st_size if stat.S_ISREG(m) else 0)
        if stat.S_ISLNK(m):
            o[k] = ('l', os.readlink(p), 0, *own)
            return
        if not stat.S_ISDIR(m) and not stat.S_ISREG(m):  # opening a pipe would wait forever
            o[k] = ('p', str(st.st_rdev), keep, *own)
            return
        need = 0o700 if stat.S_ISDIR(m) else 0o400
        mine = st.st_uid == os.geteuid()
        if keep & need != need and mine:
            os.chmod(p, keep | need)  # look inside locked things, then lock them again
        if stat.S_ISDIR(m):
            o[k] = ('d', '', keep, *own)
            for n in sorted(os.listdir(p)) if mine or os.access(p, os.R_OK | os.X_OK) else []:
                look(os.path.join(p, n), os.path.join(k, n))
        else:
            o[k] = ('f', hashlib.md5(open(p, 'rb').read()).hexdigest() if mine or os.access(p, os.R_OK) else '?', keep, *own)
        if keep & need != need and mine:
            os.chmod(p, keep)

    for n in sorted(os.listdir(d)):
        if n != '.git':
            look(os.path.join(d, n), n)
    return o


def root_snap(d):  # the same seen by root, who can look everywhere
    code = 'import hashlib, json, os, stat, sys\n' + inspect.getsource(snap) + 'print(json.dumps(snap(sys.argv[1])))'
    run = subprocess.run([*INSIDE, 'sudo', 'python3', '-c', code, d], capture_output=True, text=True, errors='surrogateescape')
    if run.returncode:
        raise RuntimeError(f'root could not look at {d}: {run.stderr[-400:]}')
    return {k: tuple(v) for k, v in json.loads(run.stdout).items()}


# For touch: when each of these was read and written last. First it can give each its own old times, so that every change shows.
TIMES = """
import json, os, sys
names = [os.path.join(sys.argv[1], x) for x in sys.stdin.read().split(chr(0))]
for i, p in enumerate(names if sys.argv[2] else []):
    os.utime(p, (10**9 + i, 10**9 + 99 * i + 9), follow_symlinks=False)
print(json.dumps([(s.st_atime_ns, s.st_mtime_ns) for s in map(os.lstat, names)]))
"""


# The engine uses these names too, so they check that $p means the user's p.
# Runs a command on a terminal of its own, where the answer to every question is y. After 5 seconds it stops: zip throws away answers that
# come before it asks for a password, and waits. The tool "script" can do the same, but waits 2 seconds after each command.
SCREEN = '''
import os, pty, select, sys, time
pid, fd = pty.fork()
if not pid:
    os.execvp('bash', ['bash', '-c', sys.argv[1]])
os.write(fd, b'y\\n' * 99)
end = time.monotonic() + 5
while time.monotonic() < end:
    if select.select([fd], [], [], 0.1)[0]:
        try:
            got = os.read(fd, 9999)
        except OSError:
            break
        if not got:
            break
        os.write(1, got)
else:
    os.kill(pid, 9)
os.waitpid(pid, 0)
'''
V = dict(
    move='mv a.log',
    p='a.log',
    f='b.log',
    dir='src',
    n='notes.txt',
    t='draft.txt',
    w='my file.txt',
    i='*.txt',
    size='build',
    args='docs',
    V='notes.txt',
)
q = lambda p: "'" + p + "'" if any(c in p for c in " []") else p
fl = lambda: q(R.choice(F + ['link.txt']))
dr = lambda: R.choice(['src', 'build', 'docs', 'empty', 'src/', 'build/', 'src/inc'])
gl = lambda: R.choice(
    [
        '*.log',
        '*.txt',
        '*',
        '*.c',
        '[ab].log',
        '?.log',
        'src/*',
        'build/*',
        'docs/*',
        '**/*.o',
        '*.zip',
        '.*env',
        '{a,b}.log',
        './*.txt',
        '"$V"',
        '$p',
        '"$f"',
        '$i',
        '$w',
        '"${w}"',
        '~+/a.log',
        '$n',
        '\\*.log',
        '"*.log"',
    ]
)
FOLDERS = ['src', 'build', 'docs', 'src/inc', 'build/tmp', 'docs/img', 'empty', 'link', 'other']
any_ = lambda: R.choice([fl, fl, dr, gl, gl])()
new = lambda *a: [lambda x=x: x for x in a]


def spell(p):  # another way to write the same name
    if p[0] in '-"$*~':
        return p
    ways = [p, './' + p, 'src/../' + p, './/' + p, '~+/' + p, p.replace('/', '//')]
    if p in FOLDERS:
        ways += [p + '/', p + '//', p + '/.']
    if p.startswith('src/'):
        ways += ['link/' + p[4:]] * 3
    return R.choice(ways)


def related():  # names that have something to do with each other: the same file twice, or a folder and what is in it
    d = R.choice(FOLDERS)
    inside = [p for p in S if p.startswith(d + '/')] or [d + '/a.log', d + '/inc', d + '/x']
    p = R.choice(F[:5] + S + FOLDERS + ['link.txt', 'chain', 'hard.log'])
    pair = R.choice(
        [
            [spell(p), spell(p)],
            [spell(d), spell(R.choice(inside))],
            [spell(d), d + '/*'],
            [spell(d), os.path.dirname(R.choice(inside))],
            [spell(R.choice(['a.log', 'docs', 'build', 'src'])), 'other/' + R.choice(['a.log', 'docs', 'build', 'src'])],
            [spell('a.log'), R.choice(['src/a.log', 'build/a.log', '*.log'])],
            [spell('notes.txt'), R.choice(['link.txt', 'chain', 'docs/notes.txt', '*.txt'])],
            [spell('b.log'), 'hard.log'],
            [spell('src'), 'link'],
            [spell('lost'), R.choice(['lost', 'other/lost', 'notes.txt'])],
        ]
    )
    R.shuffle(pair)
    return pair


def names(k):  # some names, often ones that have to do with each other
    n = R.choice(k)
    if R.random() < 0.5:
        l = related() + [any_() for _ in range(n - 1)]
        R.shuffle(l)
        return l
    return [any_() for _ in range(n)]


def options(often, rarely=()):  # some options: repeated, in any order, and sometimes written together
    l = [R.choice(often if R.random() < 0.95 or not rarely else rarely) for _ in range(R.choice([0, 1, 1, 1, 2, 2, 3]))]
    short = [o for o in l if re.fullmatch('-[A-Za-z]+', o)]
    if len(short) > 1 and R.random() < 0.5:
        l = [o for o in l if o not in short] + ['-' + ''.join(o[1:] for o in short)]
    return l


def mix(opts, words):  # options usually come first, but the tools take them anywhere before a --
    words = list(words)
    if R.random() < 0.7:
        l = opts + words
    else:
        l = words
        for o in opts:
            l.insert(R.randint(0, len(l)), o)
    if R.random() < 0.08:
        l.insert(R.randint(0, len(l)), '--')
    return ' '.join(l)


# What runs a command as somebody else, or in another shell. Every command is also tried behind these.
BEFORE = ['sudo'] * 4 + ['sudo -u other'] * 4 + ['sudo -n -H -u root --', 'sudo -uother', 'sudo --user=other', "sudo -u '#4321'", '/usr/bin/sudo', 'doas', 'doas', 'doas -u other', 'pkexec --keep-cwd', 'pkexec --keep-cwd --user other', 'pkexec', 'sudo sudo -u other', 'sudo env', 'nohup sudo']
SHELLS = ['bash -c', 'sh -c', 'sudo bash -c', 'sudo bash -c', 'sudo sh -c', 'sudo -u other bash -c', 'sudo -u other bash -c', 'su -c', 'su -c', 'su root -c', 'su other -c', 'su other -c', 'doas sh -c', 'pkexec --keep-cwd bash -c', 'su - -c', 'bash -xc']

if BOOT:
    os.chmod(TOP, 0o711)  # run0 goes there by its full path, as the other user
    BEFORE = ['run0', 'run0', 'run0 -D .', 'run0 -u other -D .', 'run0 --user=other --chdir=.', 'run0 -u other', 'run0 --nice=5 --', 'run0 sudo -u other']
    SHELLS = ['run0 bash -c', 'run0 sh -c', 'run0 -u other -D . bash -c', 'run0 --user other -D . sh -c']
BEHIND = re.compile(r'(\S*/)?(sudo|doas|su|pkexec|run0|nohup sudo) ')

FREE = ' # clean.requireForce=false'  # one() then sets this in the scratch repository


def cmd():
    k, c = one_cmd()
    if k in (*EXACT, *PACKERS) and OURS and R.random() < (0.2 if k in EXACT else 0.1) and not c.startswith('TMPDIR'):  # root may do more, and sees more
        c = 'sudo ' + c
    wrap = OURS and not c.startswith('TMPDIR') and FREE not in c and R.random() < (1 if A.wrapped else 0.25)
    inside = R.random() < 0.4
    if wrap and not inside:
        c = f'{R.choice([b for b in BEFORE if k not in PACKERS or "nohup" not in b])} {c}'  # these run on a terminal, where nohup makes a file
    if k in ('mv', 'cp', 'install', 'ln', 'sed', 'tar', 'dd', 'rm', 'rmdir', 'unlink', 'shred', 'find', *EXACT, *PACKERS) and R.random() < 0.25:  # does it end with an error?
        c += R.choice([' && ', ' || ']) + 'echo hi > after'
    if wrap and inside:
        c = f'{R.choice(SHELLS)} {shlex.quote(c)}'
        if R.random() < 0.15 and ' > after' not in c and k not in ('tar', *PACKERS):  # the outer shell opens this before the code starts
            c += ' > ' + R.choice(['b.log', 'src/main.c', 'printed.txt', 'src/printed.txt'])
    return k, c


def tar_cmd():
    """Any of what tar does, with its options as words in any order or as letters in the first word."""
    job = R.choice(['x'] * 8 + ['c'] * 5 + ['r', 'r', 'u', 'A', 'delete', 't', 'd'])
    f = R.choice(['t.tar'] * 3 + ['dot.tar', 'dot.tar', 'more.tar', 't.tgz'])
    member = lambda: R.choice(['src', 'src/', 'docs', 'src/main.c', 'src/inc', 'docs/img', 'notes.txt', 'a.log', './src', 'nofile', 'link.txt', 'link', "'*.c'", 'b.log', 'hard.log', 'empty'])
    both = ['-v', '--verbose', '-p', '-m', '--no-same-owner', '--numeric-owner', '--totals', '--checkpoint=1', '-R', '--warning=no-timestamp', '--quoting-style=shell', '--show-transformed-names', '--force-local', '-i', '-B', '-b 20', '--utc', '--full-time']
    pick = ["--exclude='*.c'", '--exclude=inc', '--exclude=src', '-X skip', '--exclude-from=skip', '--anchored', '--no-anchored', '--wildcards', '--no-wildcards', '--ignore-case', '--no-recursion', '--recursion', '--exclude-vcs', '--exclude-backups', '--no-wildcards-match-slash']
    pick += ['--transform=s,src,new,', '--xform=s/a/b/', '--strip-components=1', '--strip-components 1', '--strip=2', '-T list', '--files-from=list', '--null', '--no-null', '--unquote', '--add-file=-odd', '-N 2001-01-01', '--newer-mtime=2030-01-01', '-P']
    to = ['-C build', '-C docs', '-C src/', '-Csrc', '--directory=docs', '-C empty', '-C link', '-C other', '-C nodir', '-C ./src/..']
    rare = ['-k -U', '--mode=zzz', '-O', '--to-command=cat', '-M', '-G', '-g snap', '-I false', '-W', '--index-file=new.txt', '--index-file=a.log', '-z', '-J', '-H ustar', '-H nope', '--nope', '-t', '-w', '--occurrence', '-K src/main.c', '--restrict', '--same-owner', '-o', '--sort=name', '-V x', '--help', '-C']
    opts, words = [], []
    if job == 'x':
        opts += options(both + ['-h', '--delay-directory-restore', '--no-same-permissions', '-s'])
        opts += options(['-k', '--keep-old-files', '--skip-old-files', '--keep-newer-files', '--overwrite', '--overwrite-dir', '--no-overwrite-dir', '--keep-directory-symlink', '--backup', '--backup=numbered', '--backup=simple', '--suffix=.old', '--one-top-level', '--one-top-level=top'] + (['-U', '--unlink-first', '--recursive-unlink'] * 2 if A.removals else [])) if R.random() < 0.7 else []
        opts += [R.choice(pick)] * (R.random() < 0.35) + [R.choice(to)] * (R.random() < 0.4)
        words = [member() for _ in range(R.choice([0, 0, 0, 1, 2]))]
        opts += [R.choice(['-z', '--gzip', '--gunzip', '-I gzip'])] if f == 't.tgz' and R.random() < 0.6 else []
    elif job in 'cru':
        f = R.choice([f, 'new.tar', 'new.tar'] + (['a.log', 'src/new.tar', 'nodir/x', 'src', 'link.txt', 'lost', './new.tgz', 'new.tar.gz'] if job == 'c' else ['a.log', 'more.tar']))
        opts += options(both + ['-h', '-S', '-l', '-o', '--ignore-failed-read', '--one-file-system', '--hard-dereference', '--owner=root', '--mode=a+r', '--mtime=2020-01-01', '--sort=name', '--sort=inode', '-H posix', '-H ustar', '--format=v7', '--posix', '--clamp-mtime'])
        opts += [R.choice(pick)] * (R.random() < 0.3) + [R.choice(to)] * (R.random() < 0.15)
        if job == 'c':
            opts += R.choice([[], [], ['-z'], ['-a'], ['-z', '-a'], ['-W'], ['--backup'], ['--backup=t'], ['-I gzip'], ['--gzip'], ['-g snap'], ['--lzop']])
        opts += ['--remove-files'] if A.removals and R.random() < 0.25 else []
        words = names([1, 1, 2]) if R.random() < 0.93 else []
    elif job == 'delete':
        opts, words = options(both + ['-o', '-l', '-S', '--wildcards', '--no-recursion', '--ignore-case']), [member() for _ in range(R.choice([1, 1, 2, 0]))]
    elif job == 'A':
        opts = options(both + ['-o', '-l', '-S'])
        words = [R.choice(['more.tar', 'more.tar', 'dot.tar', 'dot.tar', 'nofile', 'src', 't.tgz'])] * R.choice([1, 1, 2, 0])
    else:
        words = [member()] * R.choice([0, 1])
    opts += [R.choice(rare)] * (R.random() < 0.07)
    long = {'x': ['--extract', '--get', '--extr'], 'c': ['--create'], 'r': ['--append'], 'u': ['--update'], 'A': ['--catenate', '--concatenate'], 'd': ['--diff', '--compare'], 't': ['--list'], 'delete': ['--delete']}[job]
    if job != 'delete' and R.random() < 0.5:  # letters first, where their words come after all of them
        letters = [job, 'f'] + [o[1] for o in opts if re.fullmatch('-[a-zA-Z]', o) and R.random() < 0.7]
        opts = [o for o in opts if not (re.fullmatch('-[a-zA-Z]', o) and o[1] in letters)]
        R.shuffle(letters)
        if R.random() < 0.4:  # with a dash, f has to come last
            letters = [x for x in letters if x != 'f'] + ['f']
            return ' '.join([f"tar -{''.join(letters)} {f}", mix(opts, words)])
        return ' '.join([f"tar {''.join(letters)} {f}", mix(opts, words)])
    opts += [R.choice(long + ['-' + job] * 2) if job != 'delete' else long[0], R.choice(['-f ' + f, '-f' + f, '--file=' + f, '--file ' + f])]
    R.shuffle(opts)
    return 'tar ' + mix(opts, words)


# The compression tools, with the endings each of them knows. The last two words say how the tests make such a file.
PACKED = {
    '.gz': 'gzip -c', '.tgz': 'gzip -c', '.Z': 'gzip -c', '-gz': 'gzip -c', '.bz2': 'bzip2 -c', '.tbz': 'bzip2 -c', '.tbz2': 'bzip2 -c', '.bz': 'bzip2 -c',
    '.xz': 'xz -c', '.txz': 'xz -c', '.lzma': 'xz -F lzma -c', '.tlz': 'xz -F lzma -c', '.zst': 'zstd -qc', '.tzst': 'zstd -qc',
}
PACKERS = {
    **dict.fromkeys(('gzip', 'gunzip', 'uncompress'), ['.gz'] * 6 + ['.tgz', '.Z', '-gz', '.zst']),
    **dict.fromkeys(('bzip2', 'bunzip2'), ['.bz2'] * 6 + ['.tbz', '.tbz2', '.bz', '.gz']),
    **dict.fromkeys(('xz', 'unxz', 'lzma', 'unlzma'), ['.xz'] * 4 + ['.txz', '.lzma', '.lzma', '.tlz', '.gz']),
    **dict.fromkeys(('zstd', 'unzstd', 'zstdmt'), ['.zst'] * 6 + ['.tzst', '.gz', '.xz', '.tgz']),
    'zip': [],
    'unzip': [],
}


def pack_cmd(k):
    ends = PACKERS[k]
    un = k in ('gunzip', 'uncompress', 'bunzip2', 'unxz', 'unlzma', 'unzstd')
    opts = []
    if not un and R.random() < 0.4:
        un = True
        opts = [R.choice(['-d', '-d', '--decompress'])]
    name = lambda: R.choice(F[:10] + S + ['link.txt', 'link', 'lost', 'hard.log', 'nofile'])
    packed = lambda: q(R.choice([lambda p: p, spell])(name()) + R.choice(ends))
    wild = lambda: R.choice(['*', 'src/*', 'docs/*', 'build/*', '**/*', '[ab]*', '{a,b}.log']) + R.choice(ends)
    often = ['-f', '-f', '-k', '-v', '-c', '-q', '-t', '--force', '--keep', '--stdout']
    if k in ('gzip', 'gunzip', 'uncompress'):
        often += ['-r', '-r', '-n', '-l', '-1', '-9']
        rare = ['-N', '--name', '-S .gz', '-S .x', '--suffix=.zst', '-a', '--recursive', '--best', '--rsyncable', '-h', '-V', '-b 9', '--synchronous', '-L', '--list', '-Z', '--nope', '-S', '--uncompress', '--no-name']
    elif k in ('bzip2', 'bunzip2'):
        rare = ['-z', '-s', '-9', '--best', '--small', '--compress', '--test', '--help', '-V', '--nope', '-x', '--', '-', '--repetitive-best', '--exponential', '-L', '-kf']
    elif k in ('xz', 'unxz', 'lzma', 'unlzma'):
        rare = ['-z', '-S .x', '--suffix=.gz', '-F xz', '--format=lzma', '--format=auto', '-F lzip', '-F raw', '-C crc32', '--check=none', '-T2', '-T 0', '--threads=x', '-e', '-0', '-Q', '-l', '--no-sync', '--single-stream', '--no-sparse', '--memlimit=1KiB']
        rare += ['-M 100%', '--lzma2=dict=1MiB', '--lzma2=zzz', '--x86', '--delta=dist=2 --lzma2', '--block-size=1MiB', '--files', '--files=x', '--ignore-check', '-H', '--version', '--info-memory', '--nope', '--robot', '-S', '--no-warn', '--to-stdout', '--flush-timeout=9']
    else:
        often += ['--rm', '--rm', '-r']
        rare = ['-z', '-o new', '-o new', '-o a.log', '-o docs', '-o nodir/x', '-o lost', '-onew', '--output-dir-flat docs', '--output-dir-flat=src', '--output-dir-flat nodir', '-19', '-3', '--ultra', '--long', '--long=27', '--fast=3', '--fast=0', '-T2', '-T0', '--threads=2', '-M64']
        rare += ['--format=gzip', '--format=xz', '--format=zstd', '--format=lz4', '--format=zip', '-C', '--no-check', '--sparse', '-D a.log', '-D nofile', '--adapt', '--exclude-compressed', '-l', '-H', '-V', '--memory=64MB', '--memlimit 64MB', '--zstd=strategy=3', '--zstd=x', '--nope', '-x', '-o', '-b1 -i0']
        rare += ['--patch-from=a.log', '--single-thread', '--no-progress', '--max', '--rsyncable', '--size-hint=9', '-B1000', '-p', '--list', '--pass-through', '--no-dictID', '--train']
    opts += options(often, rare * 4 if R.random() < 0.4 else ())
    n = R.choice([1, 1, 1, 2, 2, 3])
    if un:
        words = [R.choice([packed] * 9 + [wild, wild, any_, name])() for _ in range(n)]
        words = [w if w[0] in "'*{" else q(w.strip("'")) for w in words]
    else:
        words = names([1, 1, 2, 3]) if R.random() < 0.6 else [R.choice([packed, wild, any_, any_, any_])() for _ in range(n)]
    if R.random() < 0.1:
        words += R.choice([words[:1], ['nofile'], ['src'], ['-'], []])
    c = f'{k} {mix(opts, words)}'
    x = R.random()
    if x < 0.05:
        return 'yes | ' + c
    if x < 0.1:
        return c + R.choice([' > new', ' > a.log', ' > ' + packed(), ' > ' + R.choice(words or ['new']), ' < notes.txt'])
    if x < 0.14:
        return f'cat {R.choice(["notes.txt", "a.log", packed()])} | {k} {mix(opts, R.choice([[], [], ["-"]]))}' + R.choice(['', ' > new'])
    return c


def zip_cmd(k):
    member = lambda: R.choice(['src', 'src/', 'src/*', "'src/*'", 'docs/notes.txt', 'src/main.c', 'src/inc/a.h', 'notes.txt', 'a.log', "'*.c'", "'*.log'", 'nofile', "'[ab].log'", 'link.txt', 'link', 'b.log', '-odd', "'my file.txt'", 'src/inc/', '"*"', 'über.txt'])
    if k == 'unzip':
        f = R.choice(['t.zip'] * 4 + ['t', 'all.zip', 'all.zip', 'all', 'more.zip', 'more.zip', './t.zip', 'cut.zip', 'pass.zip', 'no.zip', 'nofile', 'src', 'a.log', '*.zip', 'none.zip'])
        often = ['-o', '-o', '-o', '-n', '-u', '-f', '-q', '-j', '-qq', '-C', '-uo', '-fo', '-D']
        rare = ['-l', '-t', '-p', '-c', '-v', '-z', '-Z', '-Z1', '-a', '-aa', '-b', '-K', '-X', '-V', '-M', '-T', '-B', '-L', '-LL', '-U', '-UU', '-:', '-^', '-h', '-hh', '-P x', '-P y', '-Y', '-x', '-o-', '--help', '-O CP437', '-DD', '-fn', '-tu']
        opts = options(often, rare * 9 if R.random() < 0.3 else ())
        to = ['-d new', '-d docs', '-d src/', '-dsrc', '-d empty', '-d link', '-d other', '-d nodir/x', '-d a.log', '-d lost', '-d .', '-d ./new/']
        if R.random() < 0.1:
            opts.append(R.choice(to))
        words = [member() for _ in range(R.choice([0, 0, 0, 0, 1, 1, 2]))]
        words += ['-x ' + ' '.join(member() for _ in range(R.choice([1, 1, 2])))] * (R.random() < 0.2)
        words += [R.choice(to)] * (R.random() < 0.35)
        words += [R.choice(['-o', '-j', '-q'])] * (R.random() < 0.03)
        return ' '.join([R.choice(['yes | '] + [''] * 15) + 'unzip', *opts, f, *words] + [R.choice([''] * 12 + ['> new.out', '> ' + R.choice([f, 't.zip', 'twin2.zip', 'a.log'])])])
    f = R.choice(['new', 'new.zip', 'new.zip', 'new', 't.zip', 't.zip', 't', 'all.zip', 'more', 'src/new.zip', 'nodir/x', 'cut.zip', 'no.zip', 'a.log', 'src', 'way.zip', 'twin.zip', 'lost.zip', '-', './new.x', 'docs/../t.zip'])
    often = ['-r', '-r', '-r', '-r', '-m', '-m', '-q', '-v', '-j', '-y', '-9', '-0', '-D', '-u', '-f', '-g', '-T', '-rm', '-qr', '--recurse-paths', '--move']
    rare = ['-d', '-d', '-d', '-R', '-R', '-X', '-X-', '-FS', '-U', '-e', '-P x', '-A', '-J', '-o', '-z', '-c', '-@', '-l', '-ll', '-k', '-i "*.c"', '-i*.c', '-x "*.c" @', '--exclude "src/*" @', '-x "*.h" -q', '-t 2001-01-01', '-tt 2030-01-01', '-t zzz', '-Z store', '-Z zzz', '-n .c:.h', '-s 0', '-s 1m', '-sf', '-sc', '-sd']
    rare += ['-nw', '-ws', '-RE', '-MM', '-DF', '-F', '-FF', '-FI', '-b docs', '-b nodir', '-lf log', '-TT true', '-O new2', '-O new2.zip', '--out a.log', '-O t.zip', '-O nodir/x', '-h', '-L', '-h2', '-db', '-dc', '-dg', '-ds 1m', '-UN=warn', '-fz-', '-fz', '-mm', '-Y', '--nope', '--re', '--', '-la', '--compress-1', '-dbdc', '-rdb-', '-D-']
    opts = options(often, rare * 9 if R.random() < 0.45 else ())
    if f != '-' and R.random() < 0.15:
        words = [member() for _ in range(R.choice([1, 1, 2]))]
        opts += ['-d'] * (R.random() < 0.6)
    else:
        words = names([1, 1, 2, 3]) if R.random() < 0.95 else []
    l = mix(opts, [f, *words])
    into = R.choice([''] * 12 + [' > new.out', ' > ' + R.choice([f, 't.zip', 'twin2.zip', 'b.log', 'hard.log', 'a.log', *words])])  # the > may empty what zip reads
    return f'{R.choice(["cat a.log | "] + [""] * 20)}zip {l}{" > new.out" if f == "-" else into}'


# The archives for these, from another tree with the same names, and then a few that are not what they seem
ZIPS = '''cd -- "$1-packed" || exit
zip -qr t.zip src docs notes.txt a.log; zip -qry all.zip . -x closed '*.zip'; zip -q more.zip src/main.c a.log b.log new.txt 'my file.txt' -- -odd; zip -qP x pass.zip a.log b.log
head -c 300 t.zip > cut.zip; echo no > no.zip; cp t.zip twin.zip; mv -- *.zip "$1"; cd -- "$1"; ln twin.zip twin2.zip; ln -s t.zip way.zip; ln -s gone lost.zip; echo 1 > shut.txt; chmod 0 shut.txt; true'''


def packed_files(c):
    """The lines that make the packed files a command talks about: most whole, some damaged, and some that are in the way."""
    ends, l = sorted(PACKED, key=len, reverse=True), []
    k = next((x for x in PACKERS if re.search(rf'(^|[ |]){x}( |$)', c)), 'gzip')
    try:
        words = [w for w in shlex.split(c) if re.fullmatch(r'[\w./ \[\]+-]+', w)]
    except ValueError:
        words = []
    words = [w for w in words if not w.endswith(('/', '.'))]
    todo = [w for w in words if w.endswith(tuple(ends)) and R.random() < 0.9] + [w + PACKERS[k][0] for w in words if R.random() < 0.15]
    todo += [R.choice(F[:8] + S) + R.choice(PACKERS[k]) for _ in range(R.choice([0, 1, 2, 3]))]
    todo += [os.path.splitext(w)[0] for w in todo if R.random() < 0.15 and k not in ('gzip',)]
    for w in dict.fromkeys(todo):
        w = w if w[0] not in '-~' else './' + w
        end = next((e for e in ends if w.endswith(e)), '')
        make = f'echo {R.randrange(10**6)}{"x" * R.choice([0, 0, 9, 99])} | {PACKED.get(end, "cat")} > "$w"'
        kind = R.choice(['ok'] * 26 + ['cut', 'cut', 'no', 'no', 'other', 'more', 'empty', 'link', 'link', 'hard', 'hard', 'folder', 'suid', 'sticky', 'closed', 'lost', 'readonly'])
        l.append(f'w={shlex.quote(w)}; mkdir -p "${{w%/*}}" 2>/dev/null; if [ -d "${{w%/*}}" ] || [ "${{w%/*}}" = "$w" ]; then [ -d "$w" ] || {{ rm -f "$w"; ' + {
            'ok': make,
            'cut': make + '; head -c 15 "$w" > cut; cat cut > "$w"; rm cut',
            'no': 'echo nothing > "$w"',
            'other': f'echo 1 | {R.choice(["gzip -c", "xz -c", "bzip2 -c"])} > "$w"',
            'more': make + f'; echo more | {R.choice(["cat", PACKED.get(end, "cat")])} >> "$w"',
            'empty': ': > "$w"',
            'link': make + '; mv "$w" packed; ln -s "$PWD/packed" "$w"',
            'hard': make + '; ln "$w" second',
            'folder': 'mkdir "$w"',
            'suid': make + '; chmod 4755 "$w"',
            'sticky': make + '; chmod 1644 "$w"',
            'closed': make + '; chmod 0 "$w"',
            'readonly': make + '; chmod 444 "$w"',
            'lost': 'ln -s gone "$w"',
        }[kind] + '; }; fi 2>/dev/null; rm -f cut')
    return '\n'.join(l)


# These say exactly what changes: a file that already has the mode or the owner isn't named. They are also tried with sudo and as root.
MODES = ['600', '600', '644', 'a-x', '755', 'a+x', 'g-w', '777', '-x', 'go=', '700', '0644', 'u=rwX,go=', 'u-x', 'a-r', '+w', 'g=u', '000', 'u+s']
MODES += ['-w', '+x', '=755', 'u=g', 'o=u-w', 'g+s', '1777', '2755', '00755', 'a=,u+rw', '-r', '+X', 'u+x,g=u,o-rwx', '+t', 'ug=rw', 'u+rwx', '8', 'u+z', 'a-st']
EXACT = ('chmod', 'chown', 'chgrp', 'touch', 'mkdir', 'mktemp', 'mkfifo', 'mknod', 'truncate')


def one_cmd():
    kinds = (
        ['mv'] * 3
        + ['cp'] * 3
        + ['install', 'ln', 'ln']
        + ['sed'] * 3
        + ['chmod', 'chmod', 'chown', 'chown', 'chgrp', 'touch', 'touch', 'mkdir', 'mkdir', 'mktemp', 'mkfifo', 'mknod', 'truncate', 'truncate', 'tar', 'redir', 'redir', 'chain', 'two', 'two', 'dd', 'tee']
        + ['silence'] * 3
        + (['git'] * 2 if GIT else [])
        + ([x for x in PACKERS if x in THERE for _ in range(2 if x in ('gzip', 'gunzip') else 1)] if A.removals else [])
        + (['rm'] * 5 + ['rmdir', 'rmdir', 'unlink', 'shred', 'shred'] + ['find'] * 3 + (['clean'] if GIT else []) if A.removals else [])
    )
    k = R.choice([x for x in kinds if x in A.only.split(',')] if A.only else kinds)
    if k == 'silence':  # commands that mostly read, but can write or run something too. Nothing shown must mean nothing changed
        f = lambda: R.choice(['a.log', 'b.log', 'notes.txt', 'src/main.c', 'new.txt', '$file', 'nofile', 'link.txt'])
        tool = R.choice(['sort', 'sort', 'uniq', 'shuf', 'awk', 'awk', 'sed', 'sdiff', 'less', 'date'])
        if tool == 'sort':
            c = mix(options(['-r', '-n', '-u', '-k 2', '-k2,2n', '-t ,', '-t:', '-s', '-c', '--key=1', '--reverse'], ['-o new.txt', '-o a.log', '-oa.log', '--output=new.txt', '--outp a.log', '-ro b.log']), names([1, 1, 2]))
        elif tool == 'uniq':
            c = mix(options(['-c', '-d', '-i', '-u', '-f 1', '-s2', '-w 3', '--count', '--skip-fields=1']), [f() for _ in range(R.choice([1, 1, 2, 2]))])
        elif tool == 'shuf':
            c = mix(options(['-n 2', '-n1', '-r -n 3', '--head-count=1'], ['-o new.txt', '-o a.log', '--output=b.log']), [f()])
        elif tool == 'awk':
            program = R.choice(['{print $1}', 'NR == 2', '{print > "new.txt"}', '{print >> "a.log"}', '{print | "cat > new.txt"}', 'BEGIN {system("echo hi > new.txt")}', '$1 < 3 {n++} END {print n}', '{print $1, v}'])
            c = mix(options(['-F:', '-F ,', '-v v=1']), []) + f" '{program}' {f()}"
        elif tool == 'sed':
            c = mix(options(['-n', '-E', '-s', '-u', '-z']), []) + ' ' + R.choice(['s/e/we/', '5p', "'s/e/E/w new.txt'", "'$!d'", "'w a.log'", "'1e echo hi > new.txt'", "'/x/,$d;s/a/w/'"]) + ' ' + ' '.join(names([1, 2]))
        elif tool == 'sdiff':
            c = mix(options(['-s', '-w 80', '-l'], ['-o new.txt']), [f(), f()])
        elif tool == 'less':
            c = mix(options(['-N', '-S', '-onew.txt', '--log-file=new.txt']), [f()])
        else:
            c = mix(options(['-u', '-R', '+%F', '-d tomorrow', '-r a.log', '--date=now']), [])
        c = f'{tool} {c}'.replace(' -- ', ' ')
        c = R.choice([c] * 5 + [f'cat {f()} | {c}', f'nice {c}', f'timeout 5 {c}', f'echo {f()} | xargs {c}', f'bash -c {shlex.quote(c)}', f'echo $({c})', f'cat <({c})', f'x=$({c})', f'{c} | cat', f'{c} | uniq'])
        return k, c + R.choice([''] * 3 + [' > new.txt', ' >> a.log', ' || echo hi > after'])
    if k in PACKERS:
        return k, zip_cmd(k) if k in ('zip', 'unzip') else pack_cmd(k)
    if k in ('mv', 'cp', 'install', 'ln'):
        keep = ['-b', '-b', '--backup', '--backup=numbered', '--backup=simple', '--backup=t', '-S .x', '--suffix=.x', '--backup=existing']
        into = ['-t docs', '--target-directory=src', '-t other', '-tbuild', '-t link', '-t nodir', '-T', '-T', '--no-target-directory']
        newer = ['-u', '-u', '--update', '--update=none', '--update=older', '--update=all', '--update=none-fail']
        to = R.choice([fl, dr, dr, dr] + new('new', 'new.txt', 'src/new.c', '$dir', 'nodir/x', 'new/', 'other', 'link', '.', 'link.txt', 'a.log', 'lost'))()
        if k == 'mv':
            often = ['-f', '-n', '-v', '-i', '--force', '--no-clobber', '--interactive', '--verbose']
            rare = keep + into + newer + ['--exchange', '--exchange', '--no-copy', '--debug', '--strip-trailing-slashes', '-Z']
        elif k == 'cp':
            often = ['-r', '-r', '-R', '-a', '-n', '-f', '-p', '-v', '-i', '-d', '--recursive', '--archive', '--no-clobber', '--force', '--preserve=mode']
            rare = keep + into + newer + ['-r', '-l', '-s', '-L', '-P', '-H', '-x', '--parents', '--parents', '--remove-destination', '--attributes-only']
            rare += ['--link', '--symbolic-link', '--dereference', '--no-preserve=mode', '--preserve=links,mode', '--sparse=never', '--reflink=auto', '--copy-contents']
            rare += ['--strip-trailing-slashes', '--keep-directory-symlink', '--debug', '--one-file-system', '--preserve=all', '--path', '--reflink', '-Z']
        elif k == 'install':
            often = ['-v', '-p', '-c', '-C', '-D', '-D', '-d', '-d', '-m 644', '-m755', '--mode=u=rw', '-m 0600', '--compare', '--preserve-timestamps']
            rare = keep + into + ['-s', '-o nobody', '-g nope', '--debug', '-Z', '--preserve-context', '-m 9', '--directory']
            to = R.choice([to, 'new/deep/x', 'docs/new/x', 'new/deep'])
        else:
            often = ['-s', '-s', '-s', '-f', '-f', '-i', '-v', '-n', '-r', '-sr', '--symbolic', '--force', '--relative']
            rare = keep + into + ['-L', '-P', '-d', '-F', '--logical', '--physical', '--no-dereference', '--directory']
        words = names([1, 1, 1, 2])
        if k == 'cp' and R.random() < 0.06:  # several things from one folder, which may be read-only
            words = R.choice([['build/*'], ['src/*.?'], ['**/*.o'], ['build/out.o', 'build/tmp/t1', 'build/main.o'], ['src/main.c', 'src/inc/a.h', 'src/util.c']])
            return k, 'cp ' + mix(['--parents'] + options(['-l', '-p', '-r', '-v', '-a', '--no-preserve=mode']), words + [R.choice(['docs', 'other', 'src', 'empty/'])])
        if R.random() < 0.06:  # what is in a folder, instead of the folder
            words = [R.choice(['src/.', 'docs/.', './src/.', 'link/.', '.', 'src/inc/..'])]
        usual = R.random() < 0.5
        opts = options(often, rare) + ([] if usual else options(rare))
        if any(o.startswith(('-t', '--target')) for o in opts) and R.random() < 0.9:
            return k, f'{k} ' + mix(opts, words)
        return k, f'{k} ' + mix(opts, words if k == 'ln' and R.random() < 0.15 else words + [to])
    if k == 'sed':
        scripts = ['s/foo/bar/', 's/=/: /g', '2d', '/host/d', "'s/[0-9]+/N/'", 's/zzz/y/', "'$d'", "'s/a$/b/;s/`x`/y/'", '"s/host/$p/"', '1!d', '5q', "'s/o/0/gp'"]
        out = lambda: R.choice(['new.txt', 'new.txt', 'src/new', 'nodir/x', 'notes.txt', 'a.log', 'docs', 'link.txt', '/dev/stdout', './new.txt', "'  my new'"]).strip("'")
        into = lambda: R.choice(['notes.txt', 'b.log', 'nofile', 'a.log', 'my file.txt', 'src', 'list.sed', 'link.txt', 'ends'])
        rich = [  # scripts that use most commands, and those that touch files
            lambda: f"'/host/w {out()}'",
            lambda: f"'s/port/PORT/w {out()}'",
            lambda: f"-n '/a/,/e/{{s/=/ /gpw {out()}\n}};$p;w {out()}'",
            lambda: f"'3r {into()}'",
            lambda: f"'/[/p]/r {into()}\n$a\\\n  the end\\\n\\twice'",
            lambda: f"'R {into()}'",
            lambda: R.choice(['q', '3q', '2Q', '1q5', "'/host/q'", "'/path/Q1'", "'/name/{s/=/q/;q}'", "'$!N;/foo.*foo/q;P;D'", "'2,4!{/port/q0}'", "'20q;s/q/Q/'", "'$q7'"]),
            lambda: R.choice(["'$!N;s/\\n/+/'", "'1h;1!H;$!d;x'", "'x;p;x'", "'G;h'", "'/port/,/name/c\\\nchanged'", "'1i\\\n  top'", "'a w x'", "'$a q'", "'0~3d'", "'2,~4s/./X/'", "'/foo/I,+1d'", 'y/abc/xyz/', "'y,/,|,;s,/,|,'"]),
            lambda: R.choice(["':a;s/^.\\{1,20\\}$/ &/;ta'", "'N;N;s/\\n/,/2;P;D'", '=', 'l', "'l 20'", 'F', "'n;d'", "'$!d'", 'd', "'s/.*//'", "'s/\\(.*\\)=\\(.*\\)/\\2=\\1/'", "'s/[/=]/w x/2'", "'\\,host,{s,o,0,;b};s/e/3/g'", "'s/[^]/]*$/w/M'", "'/a/b end;s/o/w/;:end'", 'z', "'#n\np;p'", "'2{};s/$/\\r/'"]),
            lambda: R.choice(['s/a', "'1{p'", "'p;}'", 'k', "'s/a/b/k'", "'b nowhere'", "''", "' '", "'s/\\(/x/'", "'w'", "'r'", "'5,w x'", "'1e echo hi'", "'s/host/echo hi/e'", 'e', "'s/a/b/;e'"]),
        ]
        one_script = lambda: R.choice(scripts) if R.random() < 0.5 else R.choice(rich)()
        more = options(['-n', '-E', '-r', '-s', '-u', '--quiet', '--regexp-extended'], ['-z', '-l 5', '--posix', '--debug', '--follow-symlinks', '--follow-symlinks', '-b', '--null-data', '--line-length=9', '--sandbox', '--unb', '-k', '--s', '--zero-terminated'])
        inplace = R.choice(['-i', '-i', '-i', '-i.bak', '-in', '-Ei', '-ni', '--in-place', '--in-place=.old', '-i.log', "-i'docs/*'", "-i'*~'", "-i'old_*'", '-i/x', "-i'nodir/*.x'", '--in-pl=.b'])
        opts = [inplace] * (R.random() < 0.85) + more + ['-i'] * (R.random() < 0.04)
        R.shuffle(opts)
        files = R.choice(
            [lambda: names([1, 1, 2])] * 4
            + [lambda: [fl()], lambda: [fl(), fl()], lambda: ['a.log', 'a.log.bak'], lambda: [fl(), 'nofile', fl()], lambda: [] if R.random() < 0.3 else [fl()]]
            + new(['*.txt'], ['*.log'], ['src/*.c'], ['$n', '$t'])
        )()
        if R.random() < 0.12:
            p = R.choice(['a.log', 'b.log', 'notes.txt', 'src/main.c'])
            files = [spell(p), spell(p)]
        if R.random() < 0.35:
            file = lambda: R.choice(['-f list.sed', '-flist.sed', '--file=src/w.sed', '-f q.sed', '-f nofile', '-f src', '-f notes.txt'])
            opts += [file() if R.random() < 0.4 else R.choice(['-e ', '-e ', '--expression=']) + re.sub('^-n ', '', one_script()) for _ in range(R.choice([1, 1, 2]))]
            return k, 'sed ' + mix(opts, files)
        return k, 'sed ' + mix(opts, [one_script()] + files)
    if k == 'chmod':
        mode = R.choice(MODES)
        words = [mode] + names([1, 1, 2])
        if R.random() < 0.15:  # a folder that closes before its files are reached, or after
            d = R.choice(['src', 'build', 'docs', 'src/inc'])
            words = [R.choice(['600', '600', '000', '400', 'a-rwx']), spell(d), spell(R.choice([p for p in S if p.startswith(d + '/')]))]
            if R.random() < 0.3:
                words[1:] = words[:0:-1]
        if R.random() < 0.05:
            R.shuffle(words)
        return k, 'chmod ' + mix(options(['-R', '-R', '-v', '-c', '-f', '--recursive', '--verbose', '--quiet'], ['-h', '-H', '-L', '-P', '--reference=a.log', '--reference src', '--rec', '--dereference', '--preserve-root']), words)
    if k in ('chown', 'chgrp'):
        me = R.choice([str(USER), '+%d' % USER])
        group = R.choice([str(GROUP), '100', '100', 'users', 'daemon', '1', 'nosuch', ''])
        who = group if k == 'chgrp' else R.choice([me, me, 'daemon', 'nosuch', f'{me}:{group}', f'{me}:{group}', f':{group}', f':{group}', ':', 'daemon:', 'daemon:users', f'{USER}:', "''", '1.1'])
        often = ['-R', '-R', '-v', '-c', '-f', '-h', '--recursive', '--verbose', '--silent', '--no-dereference']
        rare = ['-H', '-L', '-P', '--reference=a.log', '--dereference', '--ref=src', f'--from={USER}', f'--from={USER}', '--from=:100', '--from 1:1', '--preserve-root']
        return k, k + ' ' + mix(options(often, rare), [who or "''"] + names([1, 1, 2]))
    if k == 'touch':
        when = ['-t 202001010000', '-t 0101010101.30', '-t 13010101', "-d '2020-01-01 12:00'", "-d '1 day ago'", '-d nonsense', '-r a.log', '--reference=src', '-r nofile', '--time=mtime', '--time acc', '-h', '--no-dereference', '--no-cr']
        files = names([1, 1, 2]) + R.choice([[], ['new.txt'], ['new.txt', './new.txt'], ['nodir/x'], ['new/'], ['other/lost'], ['a.log/x'], ['-'], ['src/new', 'link/new']])
        return k, 'touch ' + mix(options(['-a', '-m', '-c', '-c', '-f', '--no-create'] + when[:4], when), files)
    if k in ('mkdir', 'mkfifo'):
        fresh = ['new', 'new', './new', 'new/sub', 'new/sub/deep', 'new/', 'src/new', 'link/new', 'nodir/../new', 'src/../new', 'new/.', 'src/inc/x/y', 'lost/x', 'a.log/x', "'my new'", '-- -new', 'x{1,2}', '~+/new', "''"]
        l = [R.choice([any_, lambda: R.choice(fresh), lambda: R.choice(fresh), lambda: R.choice(fresh)])() for _ in range(R.choice([1, 1, 2, 2, 3]))]
        l.sort(key=lambda x: x.startswith('-- '))
        often = ['-p', '-p', '-v', '--parents', '--verbose'] if k == 'mkdir' else []
        return k, k + ' ' + ' '.join(options([*often, '-m ' + R.choice(MODES), '--mode=' + R.choice(MODES)], ['-Z', '-pm700', '-x', '--context']) + l)
    if k == 'mktemp':
        l = R.choice([[], ['new.XXXX'], ['new.XXXX'], ['src/XXX'], ['nodir/fXXXX'], ['aXXXb'], ['aXX'], ['XXXX.log'], ['new'], ['a', 'b'], ['link/aXXXXXXXX']])
        return k, 'mktemp ' + mix(options(['-d', '-d', '-q', '-t', '-p src', '-p docs', '--directory', '--tmpdir'], ['-u', '--suffix=.x', '--suffix .c', '--tmpdir=build', '-p nodir', "-p ''", '--dry-run']), l)
    if k == 'mknod':
        l = [R.choice(['new', 'new', 'src/new', 'nodir/x', 'a.log', 'lost', 'link/new']), *R.choice([['p'], ['p'], ['p'], ['pipe'], ['c', '1', '3'], ['b', '7', '0'], ['p', '1', '2'], ['c'], ['z', '1', '1'], ['c', '08', '1'], []])]
        return k, 'mknod ' + mix(options(['-m ' + R.choice(MODES), '--mode=600'], ['-Z']), l)
    if k == 'truncate':
        size = R.choice(['0', '0', '5', '100', '1K', '2kB', '+10', '-10', '-1M', "'<50'", "'>50'", '/64', '%64', '%1K', '/0', '010', '5x', "''", '+1KiB', "' 7'", "'<-5'", '0x10'])
        files = names([1, 1, 2]) + R.choice([[], [], ['new.bin'], ['new.bin', './new.bin'], ['nodir/x'], ['new/'], ['a.log/x'], ['hard.log', 'b.log']])
        return k, 'truncate ' + mix([R.choice(['-s ' + size, '-s' + size, '--size=' + size])] * (R.random() < 0.95) + options(['-c', '--no-create'], ['-r a.log', '--reference=notes.txt', '-r nofile', '-o', '-s 3']) * (R.random() < 0.5), files)
    if k == 'tar':
        return k, tar_cmd()
    if k == 'redir':
        into = lambda: R.choice([fl] + new('new.txt', 'build/out.o', '$n', 'nodir/x', 'src', '/dev/null', 'link/main.c', './a.log', 'a.log'))()
        l = [R.choice(['>', '>', '>>', '>|', '2>', '&>', '&>>', '2>>']) + ' ' + into() for _ in range(R.choice([1, 1, 1, 2]))]
        l += R.choice([[], [], [], ['2>&1'], ['< ' + R.choice(['a.log', 'nofile', 'src', 'b.log', '$f'])]])
        R.shuffle(l)
        l.insert(R.choice([0, 0, 0, 0, len(l)]), R.choice(['echo hi', 'ls', 'cat a.log', 'cat', 'cp a.log fresh', 'mv b.log fresh']))
        return k, ' '.join(l)
    if k == 'git':
        paths = lambda: ' '.join(names([1, 1, 2]))
        return k, R.choice(
            [
                lambda: 'git reset ' + mix(['--hard'] + R.choice([[], [], ['-q']]), R.choice([[], ['HEAD'], ['HEAD~1'], ['nope']])),
                lambda: R.choice(['git status', 'git restore --staged .', 'git checkout -- .', 'git restore .', 'git checkout .']),
                lambda: 'git checkout -- ' + paths(),
                lambda: 'git restore ' + paths(),
                lambda: 'git restore ' + mix(R.choice([['-W'], ['--worktree'], []]), names([1, 1, 2])),
            ]
        )()
    if k == 'chain':
        return k, f"cd {R.choice(['src','build','docs'])} && " + R.choice(
            ['mv *.c ..', 'cp -r inc other', 'mv a.log b.log', 'chmod 600 *.o', 'mv notes.txt img']
        )
    if k == 'two':
        return k, R.choice(
            [
                'mv a.log c.log; cp b.log d.log',
                'mv a.log c.log && echo hi > new.txt',
                'mv nofile x || cp a.log x',
                'echo hi > one.txt; cp a.log two.txt',
                'p=b.log; mv $p z',
                'p=b.log cp $p z',
                'ls | cat && mv a.log c.log',
                'mv nofile x && echo hi > new.txt',
                'cp a.log z || mv b.log z',
                'false || mv a.log c.log',
                'cd nodir && mv a.log c.log',
                'cd nodir; mv a.log c.log',
                'mv a.log z # and mv b.log y',
                'mv a.log y & mv b.log z',
                'true && mv a.log c.log',
                'export p=x; mv $p y',
                '! mv a.log c.log && cp b.log d.log',
                '! mv nofile x && cp b.log d.log',
                'command mv a.log c.log',
                'env mv a.log c.log',
                'mv a.log c.log && mv nofile x || cp b.log d.log',
                'mv a.log c.log; echo hi > nodir/x',
                'echo hi > nodir/x; mv a.log c.log',
                'echo hi > nodir/x && mv a.log c.log',
                'echo hi > src || mv a.log c.log',
                'mv a.log c.log > nodir/x; cp b.log d.log',
                'cp a.log x > src; cp b.log y',
            ]
        )
    if k == 'dd':
        l = [R.choice(['if=a.log', 'if=a.log', 'if=$p', 'if=nofile', 'if=src', 'if=link.txt', 'if=notes.txt', 'if="my file.txt"'])]
        l += ['of=' + R.choice(['b.log', 'new.img', 'nodir/x', 'src', '$f', '"my file.txt"', '/dev/null', 'a.log', './a.log', 'link.txt', 'hard.log'])] * (R.random() < 0.9)
        l += R.choice([[], [], [], ['bs=1'], ['bs=4k', 'count=1'], ['conv=notrunc'], ['status=none'], ['conv=fsync'], ['count=0'], ['of=other.img']])
        R.shuffle(l)
        return k, 'dd ' + ' '.join(l)
    if k == 'tee':
        files = names([1, 1, 2]) + R.choice([[], [], ['new.txt'], ['nodir/x'], ['/dev/null'], ['src'], ['new.txt', './new.txt']])
        return k, f"{R.choice(['echo hi', 'ls', 'cat a.log'])} | tee " + mix(options(['-a', '-a', '-i', '--append'], ['-p', '--output-error=warn']), files)
    if k == 'find':
        roots = R.choice([['.'], ['src'], ['build'], ['src', 'docs'], ['./build'], ['$args'], [], ['link'], ['link/'], ['./'], ['other'], ['nofile', 'src'], ['empty'], related()])
        tests = ["-name '*.log'", "-name '*.txt'", '-type f', '-type f', '-type d', '-type l', '-empty', '-size +200c', "-name '*.[ch]'", "-name 't*'", '-iname SRC']
        tests += ["-path '*/inc*'", '-name inc', '-writable', '-perm -u+w', '-newer a.log', '-mtime -1', '-samefile b.log', '-print', '-print0', "-printf '%p\\n'", '-links 1', '-true']
        tests += ['-links +1', '-xtype f', '-xtype l', '-xtype d', '-readable', '-executable', '-ls', "-regex '.*/[a-m]*'", '-type f,l', "-lname '*t*'", '-user nobody', '-nouser', '-uid +5', '-amin +9999', '-newermt 2001-09-09', "-wholename '*c*'", '-false', '-size -1k']
        write = lambda: R.choice(['-fprint', '-fprint', '-fprint0', '-fls']) + ' ' + f if R.random() < 0.8 else f"-fprintf {f} '%p %s\\n'"
        out = ['new.txt', 'new.txt', 'found.log', 'docs/new.txt', 'nodir/x', 'a.log', 'notes.txt', 'src', '/dev/stdout', 'link.txt', './new.txt']
        l = []
        for _ in range(R.choice([0, 1, 1, 2, 2, 3])):
            t = R.choice(['', '', '', '! ', '-not ']) + R.choice(tests)
            if R.random() < 0.15:
                t = f'\\( {t} -o {R.choice(tests)} \\)'
            l.append(t)
        quiet = R.random() < 0.25  # only a list, and nothing is deleted
        if not quiet:
            l.insert(R.choice([len(l), len(l), R.randint(0, len(l))]), '-delete')
        for _ in range(R.choice([1, 1, 2]) if quiet else R.random() < 0.15):
            f = R.choice(out)
            l.insert(R.randint(0, len(l)), write())
        if R.random() < 0.1:
            l.insert(R.randint(0, len(l)), R.choice(['-prune', '-quit', '-quit', '-delete'][: 3 if quiet else 4]))
        if R.random() < 0.04:
            l.insert(R.randint(0, len(l)), R.choice(['-bogus', '-name', '-type q', '-version', '--help', 'src', '-user nosuch', "-printf '%p%'", '-newer nofile', '-files0-from nofile', '-exec true \\;', '\\(']))
        for i in range(len(l) - 1, 0, -1):
            if R.random() < 0.15:
                l.insert(i, R.choice(['-o', '-o', '-a', ',', '-or', '-and']))
        for _ in range(R.choice([0, 0, 0, 1, 1, 2])):
            o = R.choice(['-maxdepth 1', '-mindepth 1', '-maxdepth 2', '-depth', '-d'] * 2 + ['-xdev', '-daystart', '-noleaf', '-mount', '-follow', '-ignore_readdir_race', '-nowarn', '-regextype egrep'])
            l.insert(R.choice([0, 0, R.randint(0, len(l))]), o)
        lead = R.choice(['-L', '-H', '-P', '-O3', '-O1', '-D tree', '-L -O2', '--']).split(' ') if R.random() < 0.12 else []
        return k, ' '.join(['find', *lead, *roots, *l])
    if k == 'rmdir':
        d = R.choice(['src/inc', 'build/tmp', 'docs/img', 'empty', 'empty/inside', 'other/docs', 'link', 'src', './empty/inside', 'docs/../empty', '-dir'])
        words = R.choice([[d], [spell('empty'), d], [d, os.path.dirname(d) or d], ['empty', 'empty'], names([1, 2]), ['empty/.'], ['empty/inside', 'empty'], ['empty', 'empty/inside']])
        return k, 'rmdir ' + mix(options(['-p', '-p', '--parents', '-v', '--ignore-fail-on-non-empty', '--ignore'], ['--path', '-x']), words)
    if k == 'unlink':
        return k, 'unlink ' + mix(options(['-f'], ['--help']) if R.random() < 0.05 else [], names([1]) if R.random() < 0.3 else [any_()])
    if k == 'shred':
        often = ['-u', '-u', '-f', '-v', '-z', '-x', '-n 1', '-n1', '--remove', '--force', '--zero']
        rare = ['-n0', '-s 5', '-s0', '--size=2K', '--remove=unlink', '--remove=wipe', '--random-source=/dev/zero', '--random-source=nofile', '--iterations=x', '--exact']
        return k, 'shred ' + mix(options(often, rare), names([1, 1, 2]))
    if k == 'clean':
        opts = options(['-f', '-f', '-d', '-x', '-X', '-q', '--force', '-ff'], ['-n', '-e x', '-i', '--dry-run'])
        c = 'git clean ' + mix(opts + ['-f'] * (R.random() < 0.7), R.choice([[], [], ['nest'], names([1, 1, 2])]))
        return k, c + FREE * (R.random() < 0.15)
    if R.random() < 0.1:  # a folder that is only empty once the names before it are gone
        d = R.choice(['src/inc', 'build/tmp', 'docs/img', 'empty', 'other/docs'])
        l = [d + '/*', spell(d)] + [any_()] * (R.random() < 0.3)
        if R.random() < 0.3:
            R.shuffle(l)
        return k, 'rm ' + mix([R.choice(['-d', '-d', '--dir', '-dv', '-fd'])], l)
    if R.random() < 0.06:  # a link with a slash at the end
        return k, 'rm ' + mix(options(['-r', '-r', '-f', '-d', '-i', '-I']), ['link' + R.choice(['/', '//'])] + [any_()] * (R.random() < 0.2))
    often = ['-r', '-r', '-R', '-f', '-f', '-d', '-v', '-i', '-I', '--recursive', '--force', '--dir', '--interactive=never', '--interactive=once']
    return k, 'rm ' + mix(options(often, ['--one-file-system', '--verbose', '--preserve-root', '--preserve-root=all', '--interactive', '--interactive=no', '--interactive=yes', '-x', '--rec', '--no-p']), names([1, 1, 1, 2, 3]))


# The packed files for the lines below, next to those of the full tree
PACKED_KNOWN = '''
for x in '.gz gzip' '.bz2 bzip2' '.xz xz' '.lzma xz -F lzma' '.zst zstd'; do
    e=${x%% *} t=${x#* }
    echo packed | $t -c > new$e; echo other | $t -c > a.log$e; echo tar | $t -c > src/b.log$e; head -c 15 new$e > cut$e; echo nothing > no$e; ln -s new$e way$e
    echo 1 | $t -c > two$e; ln two$e second$e; mkdir full$e
done
echo 1 > full; mkdir box box2.gz; cp new.gz box.gz; cp new.gz src/..gz; ln -s gone dead.gz; cp new.bz2 lost.bz2; cp new.zst odd.gz; cp new.gz dead.gz.gz; cp new.gz twice.tgz.gz; echo packed | gzip > tail.gz; echo more >> tail.gz; chmod 0 two.zst; echo 1 > two; zstd -qc full > link.zst; zstd -qc full > src/.tzst
'''

# Mistakes we made once, and commands close to them. Every run tries these too, in a folder where all the files are there.
KNOWN = {
    'install': [
        'install a.log new',
        'install a.log b.log',
        'install -m 644 a.log b.log docs',
        'install a.log link.txt',
        'install a.log a.log || cp a.log new.txt',
        'install src docs || cp a.log new.txt',
        'install src a.log docs || cp b.log new.txt',
        'install nofile docs || cp a.log new.txt',
        'install a.log src/a.log docs || cp b.log new.txt',
        'install a.log ./a.log docs || cp b.log new.txt',
        'install -b a.log b.log',
        'install -bS .x a.log b.log docs',
        'install -D a.log new/deep/x',
        'install -Dt new/deep a.log b.log',
        'install -D nofile new/deep/x || cp a.log new.txt',
        'install -t new/deep a.log || cp a.log new.txt',
        'install -D a.log src',
        'install -T a.log docs || cp a.log new.txt',
        'install -d new/deep src docs/new',
        'install -d src a.log || cp a.log new.txt',
        'install -dm 700 src src/inc',
        'install -d -m700 src// link',
        'install -d -m 711 .',
        'install -d -m 600 docs link docs',
        'install -d -m 700 link new',  # the folder changes, not the link
        'install -d -T src docs new || cp a.log new.txt',
        'install -d -s new || cp a.log new.txt',
        'install -d -t docs new || cp a.log new.txt',
        'install -d || cp a.log new.txt',
        'install -m 9 a.log new || cp a.log new.txt',
        'install -C a.log b.log',
        'install -m u=rw,go=r a.log b.log',
        'install -o nosuchuser a.log new || cp a.log new.txt',
        'install -g nosuchgroup a.log new || cp a.log new.txt',
        'install -o root a.log new || cp a.log new.txt',
        'install lost new || cp a.log new.txt',
        'install a.log lost',
    ],
    'ln': [
        'ln -i -d -T src/. link || cp a.log new.txt',
        'ln -fs link.txt notes.txt || cp a.log new.txt',
        'ln -is link.txt notes.txt',
        'ln -s -i -r ./lost lost',
        'ln -sf src/ other',
        'ln -sf a.log .//a.log src/a.log docs',
        'ln a.log new',
        'ln -s a.log new',
        'ln -s a.log docs/new',
        'ln -s ../a.log docs/new',
        'ln -s ~+/a.log docs/new',
        'ln -sr a.log docs/new',
        'ln -sr src/inc docs',
        'ln -s nofile new',
        'ln nofile new || cp a.log new.txt',
        'ln a.log b.log || cp a.log new.txt',
        'ln -s a.log b.log || cp a.log new.txt',
        'ln -f a.log b.log',
        'ln -sf a.log b.log',
        'ln -i a.log b.log',
        'ln -si a.log b.log',
        'ln -f b.log hard.log && cp a.log new.txt',
        'ln -f a.log a.log || cp b.log new.txt',
        'ln -sf a.log a.log || cp b.log new.txt',
        'ln -sf a.log ./a.log || cp b.log new.txt',
        'ln -sb a.log a.log',
        'ln -sb a.log b.log',
        'ln -b a.log b.log',
        'ln -b a.log a.log || cp b.log new.txt',
        'ln -s --backup=numbered a.log kept/b.log',
        'ln -b -s notes.txt',
        'ln -s src/main.c',
        'ln src/main.c src/util.c',
        'ln src/main.c',
        'ln -s src',
        'ln -s src link',
        'ln -sf docs link',
        'ln -sfn docs link',
        'ln -snf docs link/',
        'ln -sfT docs link',
        'ln -sT a.log docs || cp a.log new.txt',
        'ln -sfT a.log docs || cp a.log new.txt',
        'ln -st docs ../a.log ../nofile ../b.log',
        'ln -s a.log src/a.log docs || cp a.log new.txt',
        'ln -sf a.log src/a.log docs',
        'ln -f a.log src/a.log docs || cp a.log new.txt',
        'ln -ris src link .',
        'ln -n a.log b.log link || cp a.log new.txt',
        'ln src new || cp a.log new.txt',
        'ln -d src new || cp a.log new.txt',
        'ln -r a.log new || cp a.log new.txt',
        'ln -s a.log new/ || cp a.log new.txt',
        'ln -s a.log nodir/x || cp a.log new.txt',
        'ln -P link.txt new',
        'ln -L link.txt new',
        'ln -L lost new || cp a.log new.txt',
        'ln -P lost new',
        'ln a.log kept/a.log . -f || cp b.log new.txt',
        'ln link.txt notes.txt || cp a.log new.txt',
        'ln -f notes.txt link.txt',
        'ln -f link.txt notes.txt',
        'ln || cp a.log new.txt',
    ],
    'mv': [
        'mv -b a.log b.log',
        'mv -b kept/a.log kept/b.log',
        'mv -b b.log kept/a.log',
        'mv --backup=numbered kept/draft.txt kept/b.log',
        'mv -b --suffix=.x a.log b.log',
        'mv --backup=simple kept/a.log~ kept/a.log || cp a.log new.txt',
        'mv --backup=numbered kept/a.log~ kept/a.log',
        'mv -b a.log kept/draft.txt',
        'mv -bT src docs',
        'mv -bT a.log docs',
        'mv -b src/main.c b.log docs',
        'mv -b b.log hard.log',
        'mv -b a.log a.log',
        'mv -b notes.txt link.txt',
        'mv -u a.log b.log && cp a.log new.txt',
        'mv -u b.log a.log',
        'mv -u src/a.log docs/notes.txt .',
        'mv -t docs a.log b.log',
        'mv -t nodir a.log || cp a.log new.txt',
        'mv a.log -tdocs',
        'mv -T a.log docs || cp a.log new.txt',
        'mv -T docs empty/inside',
        'mv -t docs -T a.log || cp a.log new.txt',
        'mv --strip-trailing-slashes link/ -t docs',
        'mv --strip-trailing-slashes src/ new',
        'mv --back=t a.log b.log',
        'mv -S',
        'mv --no-such a.log b.log || cp a.log new.txt',
        'mv docs/. lost || cp a.log new.txt',
        'mv -i src/. src',
        'mv -i src/. docs',
        'mv --update=none a.log b.log',
        'mv --update=none-fail a.log b.log || cp b.log new.txt',
        'mv --exchange a.log src',
        'mv --exchange b.log new || cp a.log new.txt',
        'mv --exchange src src/inc || cp a.log new.txt',
        'mv -i docs/. lost || cp a.log new.txt',
        'mv --strip-trailing-slashes -T a.log new.txt/',
        'mv -i -T --backup=t src/inc/.. a.log',
        'mv -i src/inc/.. src/inc || cp a.log new.txt',
        'mv -T -u .env build/ && cp a.log new.txt',
        'mv -T -n .env build/',
        'mv -T .env build/ || cp a.log new.txt',
        'mv notes.txt link.txt && cp a.log new.txt',
        'mv link.txt notes.txt || cp a.log new.txt',
        'mv notes.txt src/../link.txt',
        'mv -n notes.txt link.txt',
        'mv -n a.log a.log',
        'mv -n docs .',
        'mv -n other/build .',
        'mv -n empty other',
        'mv -n a.log a.log other',
        'mv -n a.log src/a.log docs',
        'mv -n src/a.log a.log a.log docs',
        'mv link.txt src/../link.txt || cp a.log new.txt',
        'mv notes.txt ./notes.txt || cp a.log new.txt',
        'mv a.log src/../a.log || cp a.log new.txt',
        'mv link src',
        'mv build// src',
        'mv link new/ || cp a.log new.txt',
        'mv notes.txt chain',
        'mv chain link.txt',
        'mv link.txt chain',
        'mv chain notes.txt || cp a.log new.txt',
        'mv b.log hard.log || cp a.log new.txt',
        'mv other/b.log hard.log',
        'mv other/b.log b.log || cp a.log new.txt',
        'mv other/b.log . || cp a.log new.txt',
        'mv b.log other && cp a.log new.txt',
        'mv link other',
        'mv src other || cp a.log new.txt',
        'mv empty/ other || cp a.log new.txt',
        'mv other/src . || cp a.log new.txt',
        'mv build other/build docs || cp a.log new.txt',
        'mv other/build build docs || cp a.log new.txt',
        'mv src link',
        'mv a.log a.log docs || cp b.log new.txt',
        'mv a.log src/a.log docs || cp b.log new.txt',
        'mv -n -f a.log b.log',
        'mv -f -n a.log b.log',
        'mv -fn a.log b.log',
        'mv -i -n a.log b.log',
        'mv -n -i a.log b.log',
        'mv -if a.log b.log',
        'mv --interactive --force a.log b.log',
        'mv -i a.log new',
        'mv a.log || cp b.log new.txt',
        'mv -i a.log a.log',
        'mv -i link/ .',
        'mv -i link .',
        'mv -i src/inc other/docs docs',
        'mv -i a.log src/a.log docs',
        'mv -i other/src src docs',
        'mv -i src other/src docs',
        'mv a.log b.log src docs',
        'mv other/lost other || cp a.log new.txt',
        'mv other/lost ./other/lost',
        'mv -i lost src/../lost',
        'mv -n lost lost',
        'mv a.log other/lost other || cp b.log new.txt',
        'mv lost other && cp a.log new.txt',
    ],
    'cp': [
        'cp -T -u .env build/ && cp a.log new.txt',
        'cp -T .env build/ || cp a.log new.txt',
        'cp -b a.log b.log',
        'cp -b kept/a.log kept/b.log',
        'cp -b b.log kept/a.log',
        'cp -b a.log a.log || cp a.log new.txt',
        'cp -bf a.log a.log',
        'cp -bf kept/b.log kept/b.log',
        'cp -b b.log hard.log',
        'cp -b link.txt notes.txt || cp a.log new.txt',
        'cp -b notes.txt link.txt',
        'cp -rb other/build new',
        'cp -rb docs other',
        'cp -rb other/docs .',
        'cp -u a.log b.log',
        'cp -u b.log a.log',
        'cp -ru docs other',
        'cp -ru other/docs .',
        'cp -au src/a.log docs/notes.txt .',
        'cp -t docs a.log b.log',
        'cp -rt other docs src',
        'cp -T a.log new',
        'cp -rT src docs',
        'cp -T a.log docs || cp a.log new.txt',
        'cp -rT docs link || cp a.log new.txt',
        'cp -r src/. docs',
        'cp -r src/. new',
        'cp -r docs/. link',
        'cp -a src/inc/.. docs',
        'cp src/. docs || cp a.log new.txt',
        'cp --parents src/inc/a.h docs',
        'cp --parents src/a.log src/main.c docs/notes.txt other',
        'cp --parents src/inc/nofile docs || cp a.log new.txt',
        'cp --parents src/inc docs || cp a.log new.txt',
        'cp -r --parents ./src//inc/ docs',
        'cp -d --parents src/. src || cp a.log new.txt',
        'cp --parents src/a.log new || cp a.log new.txt',
        'cp --path src/a.log docs',
        'cp --parents ~+/nofile other',
        'cp -l a.log new',
        'cp -l a.log b.log || cp a.log new.txt',
        'cp -lf a.log b.log',
        'cp -l b.log hard.log && cp a.log new.txt',
        'cp -rl src new',
        'cp -rl docs other',
        'cp docs new -vr -l --link || cp a.log new.txt',
        'cp -s a.log new',
        'cp -s a.log docs/new || cp a.log new.txt',
        'cp -s a.log b.log || cp a.log new.txt',
        'cp -sf a.log b.log',
        'cp -rs ~+/src new',
        'cp -rs src new || cp a.log new.txt',
        'cp -s ~+/a.log ~+/b.log docs',
        'cp -ls a.log new || cp a.log new.txt',
        'cp --remove-destination a.log b.log',
        'cp --remove-destination notes.txt link.txt',
        'cp --remove-destination a.log link.txt',
        'cp --attributes-only a.log new',
        'cp --attributes-only a.log b.log && cp a.log new.txt',
        'cp -P link.txt new',
        'cp -H link new || cp a.log new.txt',
        'cp -rH link new',
        'cp -rH link docs new',
        'cp -x a.log b.log',
        'cp --preserve=mode,li --no-preserve=all a.log b.log',
        'cp --preserve=nothing a.log b.log || cp a.log new.txt',
        'cp --sparse=sometimes a.log b.log || cp a.log new.txt',
        'cp --reflink=auto a.log b.log',
        'cp --update=none a.log b.log && cp a.log new.txt',
        'cp --help a.log b.log && cp a.log new.txt',
        'cp a.log lost || cp a.log new.txt',
        'cp -P lost link.txt',
        'cp -r lost link new || cp a.log new.txt',
        'cp -r kept new && cp a.log new.txt',
        'cp --suffix= -b a.log b.log',
        'cp -r docs/* docs src/',
        'cp -r docs docs/* src/ && cp a.log new.txt',
        'cp -a src/* src build',
        'cp -rn docs/* docs src/ || cp a.log new.txt',
        'cp -rn src other || cp a.log new.txt',
        'cp -n docs . || cp a.log new.txt',
        'cp -n link docs . || cp a.log new.txt',
        'cp -n a.log src/a.log docs',
        'cp -n notes.txt link.txt',
        'cp -n a.log a.log other',
        'cp -n other/build .',
        'cp -rn docs .',
        'cp -r src/inc src/ build/ || cp a.log new.txt',
        'cp -r build/tmp build src',
        'cp -r build/tmp build// src',
        'cp -r build/tmp ./src/../build docs/',
        'cp -r docs docs/ ./docs src && cp a.log new.txt',
        'cp a.log ./a.log docs && cp b.log new.txt',
        'cp a.log src/a.log docs || cp b.log new.txt',
        'cp notes.txt link.txt || cp a.log new.txt',
        'cp -a notes.txt link.txt || cp a.log new.txt',
        'cp -a link.txt notes.txt || cp a.log new.txt',
        'cp -a link.txt link.txt || cp a.log new.txt',
        'cp b.log hard.log || cp a.log new.txt',
        'cp a.log other/a.log docs || cp b.log new.txt',
        'cp b.log other/b.log docs || cp a.log new.txt',
        'cp build other/build docs || cp a.log new.txt',
        'cp -r build other/build docs || cp a.log new.txt',
        'cp -r other/build build docs || cp a.log new.txt',
        'cp -r src other || cp a.log new.txt',
        'cp -r empty other || cp a.log new.txt',
        'cp -ri other/src src docs',
        'cp -r other/src src docs || cp a.log new.txt',
        'cp -r link/inc src docs || cp a.log new.txt',
        'cp -r src/inc other build || cp a.log new.txt',
        'cp -r -- -dir new',
        'cp -r -- -dir/in -dir docs || cp a.log new.txt',
        'cp link/main.c link/main.c docs && cp a.log new.txt',
        'cp link.txt ./link.txt docs && cp a.log new.txt',
        'cp -r src/inc link/inc docs && cp a.log new.txt',
        'cp -r build/// new',
        'cp link docs || cp a.log new.txt',
        'cp -d link docs && cp a.log new.txt',
        'cp -r link new/ || cp a.log new.txt',
        'cp -r docs . || cp a.log new.txt',
        'cp -a link.txt chain',
        'cp -d chain link.txt',
        'cp -r link other',
        'cp -n -f a.log b.log',
        'cp -i -n a.log b.log',
        'cp -n -i a.log b.log',
        'cp -i a.log new',
        'cp -i src docs',
        'cp -ri docs other',
        'cp -i a.log a.log',
        'cp -i a.log src/a.log docs',
        'cp lost new || cp a.log new.txt',
        'cp lost a.log docs || cp b.log new.txt',
        'cp -d lost new && cp a.log new.txt',
    ],
    'sed': [
        'sed -i 1d a.log b.log',
        'sed -i.bak -i 1d a.log',
        'ln a.log a.log.bak; sed -i.bak 1d a.log',
        "sed -i 'w new.txt' a.log --bogus",
        'sed 1d nofile a.log && cp a.log new.txt',
        'sed 1d src && cp a.log new.txt',
        "sed '/[/p]/r notes.txt' a.log && cp a.log new.txt",
        "sed -n 'w new.txt' nofile && cp a.log b.log",
        'sed -i 1d || cp a.log new.txt',
        'sed -i 2q a.log b.log',
        'sed -i 2q3 a.log b.log || cp a.log new.txt',
        "sed -i -e 1d -e '/x/Iq' a.log b.log",
        "sed -n 'w b.log' b.log",
        "sed 'w new.txt' a.log new.txt && cp a.log after",  # sed makes new.txt before it looks for it
        "sed -n 'w new.txt' ./new.txt nofile || cp a.log after",
        "sed 's/a/b/w new.txt' a.log",
        "sed -u 'w new.txt' a.log",
        'sed -u 5p a.log >> b.log',
        'sed -i "r notes.txt" a.log',
        "sed -i 's/x/y/' a.log nofile b.log || cp a.log new.txt",
        'sed -i -z s/=/:/ a.log',
        'sed -n -i p a.log',
        'sed -i -n /nothing/p a.log',
        "sed -i'docs/*' 1d a.log",
        "sed -i'old_*' 1d src/main.c || cp a.log new.txt",
        'sed -i --follow-symlinks 1d link.txt',
        'sed -i --follow-symlinks 1d lost a.log',
        'sed -i 1d closed a.log || cp b.log new.txt',
        'sed -i s/a a.log || cp a.log new.txt',
        "sed -i 's/[/]/w x/' a.log",
        "sed -i 'a w x' a.log",
        "sed -i '1{w new.txt\n}' a.log b.log",
        'sed -i.bak 1d a.log b.log',
        'sed -i 1d notes.txt link.txt',
        'sed -i 1d a.log src b.log',
        "sed -i 's/[0-9]+/N/' a.log -E",
        'sed -i a.log -e 1d',
        'sed -i 2q a.log',
        'sed -i s/q/x/ a.log b.log',
        'sed 1d nofile || cp a.log new.txt',
    ],
    'chmod': [
        'chmod -v 644 src/inc/a.h ./src -R || echo hi > after',  # your own folder is closed to you by then, but not to root
        'chmod 644 other/src/inc other',  # afterwards, nobody gets through other to see where its link src leads
        'chmod 600 src src/main.c',
        'chmod 600 src/main.c src',
        'chmod 600 src/ ./src/inc/a.h a.log',
        'chmod a-x src link/main.c',
        'chmod g=u a.log src notes.txt',
        'chmod 700 src src/main.c',
        'chmod -R 600 src src/inc',
        'chmod 600 a.log a.log ./a.log',
        'chmod -R 755 src src/inc src/main.c',
        'chmod a.log 600',
        'chmod a.log -x',
        'chmod -x -odd a.log',
        'chmod -R 600 -- -dir || echo hi > after',
        'chmod -R -x || echo hi > after',
        'chmod src 700 -v a.log',
        'chmod -- --recursive 600 a.log',
        'chmod -- -x a.log',
        'chmod link link/',
        'chmod -R 700 link/',
        'chmod 700 link link/',
        'chmod -v 700 link/. link',
        'chmod -h 600 a.log link.txt notes.txt link src',
        'chmod 644 a.log b.log',  # has it already, so nothing changes
        'chmod 600 a.log; echo hi >> b.log',
        'chmod u=g,g=u a.log ./a.log hard.log b.log',
        'chmod g+X,u+x a.log ./a.log',
        'chmod -R a=,u+rw link src//',
        'chmod -R u+rwX,go= src link',
        'chmod g=u link/main.c src/main.c',
        'chmod -R -x src || cp a.log new.txt',
        'chmod 1755,u+x a.log',
        'chmod 00755 src',
        'chmod 01777 docs && echo hi > after',
        'chmod =600 a.log',
        'chmod u=x8 a.log || cp a.log new.txt',
        'chmod 600 closed a.log',
        'chmod 644 lost || cp a.log new.txt',
        'chmod -R 700 link',
        'chmod --ref=src a.log',
        'chmod --re=src a.log || cp a.log new.txt',
        'chmod +w a.log --reference=src || cp a.log new.txt',
        'chmod 600 /etc/passwd || cp a.log new.txt',
        'chmod 600 a.log /etc/passwd || cp a.log new.txt',
    ],
    'chown': [
        'chown 1 a.log || cp a.log new.txt',
        'chown : a.log && cp a.log new.txt',
        "chown '' a.log && cp a.log new.txt",
        'chown : /etc/passwd && cp a.log new.txt',
        f'chown {USER} /etc/passwd || cp a.log new.txt',
        f'chown {USER}:{GROUP} -R . && cp a.log new.txt',
        f'chown {USER}: a.log || cp a.log new.txt',
        'chown 1x a.log || cp a.log new.txt',
        'chown 4294967295 a.log || cp a.log new.txt',
        'chown :99999999999 a.log || cp a.log new.txt',
        'chown -h -R : lost && cp a.log new.txt',
        'chown : lost || cp a.log new.txt',
        'chown -R --dereference : src || cp a.log new.txt',
        'chown --from=1 2 a.log && cp a.log new.txt',
        'chown nobody || cp a.log new.txt',
        'chown --reference=b.log a.log && cp a.log new.txt',
        'chown --reference=b.log || cp a.log new.txt',
    ],
    'chgrp': [
        'chgrp 1 a.log || cp a.log new.txt',
        "chgrp '' a.log lost || cp a.log new.txt",
        f'chgrp -h -R {GROUP} . && cp a.log new.txt',
        'chgrp 1x a.log || cp a.log new.txt',
    ],
    'touch': [
        'touch a.log ./a.log new ./new',
        'touch lost nowhere',
        'touch lost other/lost || echo hi > after',
        'touch new/ || echo hi > after',
        'touch nodir/../new || echo hi > after',
        'touch new new/x || echo hi > after',
        'touch -c new a.log/x nodir/x || echo hi > after',
        'touch -c new nodir/x && echo hi > after',
        'touch -h new || echo hi > after',
        'touch -h lost link.txt chain',
        'touch -a b.log src',
        'touch closed',
        'touch -m /etc/passwd || echo hi > after',
        'touch -t 02301200 a.log || echo hi > after',
        'touch -t 3501011200.30 a.log',  # not after 2038, which Python can't read on 32 bits
        'touch -t 01011200 -d now a.log || echo hi > after',
        'touch -r a.log -d yesterday a.log',
        'touch -r a.log a.log',
        'touch -r nofile a.log new || echo hi > after',
        'touch --time=acc a.log',
        'touch --time=x a.log || echo hi > after',
        "touch '' || echo hi > after",
        'touch - && echo hi > after',
        'touch *.zip',
        "touch 'x[$(touch pwned)]' './x[$(touch pwned)]' 'x]y'",
        'touch --help && echo hi > after',
    ],
    'mkdir': [
        'mkdir new new/a new',
        'mkdir new/a new',
        'mkdir -p new/a/b new/c other/docs/x',
        'mkdir -p new/ new/. src/./x',
        'mkdir new/. || cp a.log new.txt',
        'mkdir src/. || cp a.log new.txt',
        'mkdir -p src a.log || cp a.log new.txt',
        'mkdir -p a.log/x new || cp a.log new.txt',
        'mkdir -p lost/x || cp a.log new.txt',
        'mkdir lost/ || cp a.log new.txt',
        'mkdir -p other/../new/x link/new src/new',
        'mkdir -m 0 new new/x || cp a.log new.txt',
        'mkdir -m ug=rw -p new new/. || cp a.log new.txt',
        'mkdir -p -m 660 new/. new/. && cp a.log new.txt',
        'mkdir -p -m 660 new ./new/ && cp a.log new.txt',
        'mkdir -p -m 700 new new/. && cp a.log new.txt',
        'mkdir -pm 0 new/x new/x/y || cp a.log new.txt',
        'mkdir -m 9 new || cp a.log new.txt',
        'mkdir -m u=rwx,go= new',
        "mkdir -p '' new || cp a.log new.txt",
        "mkdir -p 'a]/$(touch pwned)b/c' 'a]/$(touch pwned)b/d' 'x[$(touch pwned)]'",
        "mkdir 'x[$(touch pwned)]' 'x[$(touch pwned)]/new'",
        'mkdir -p ///tmp//. && cp a.log new.txt',
    ],
    'mkfifo': ['mkfifo new ./new src/new link/new', 'mkfifo lost || cp a.log new.txt', 'mkfifo new/ || cp a.log new.txt', 'mkfifo -m u+s new || cp a.log new.txt'],
    'mknod': ['mknod new p', 'mknod new c 1 3 || cp a.log new.txt', *(['sudo mknod new c 1 3 && cp a.log new.txt', 'sudo mknod -m 600 new b 7 0 || cp a.log new.txt'] if OURS else []), 'mknod new p 1 || cp a.log new.txt', 'mknod a.log p || cp a.log new.txt', 'mknod new || cp a.log new.txt'],
    'mktemp': [
        'mktemp',
        'mktemp -d',
        'mktemp -p src -d XXXX.d',
        'mktemp -p src -p docs',
        'mktemp -t newXXX',
        'mktemp aXXXb.XXc || cp a.log new.txt',
        'mktemp --suffix= aXXXc || cp a.log new.txt',
        'mktemp -u nodir/XXX && cp a.log new.txt',
        'mktemp nodir/XXX || cp a.log new.txt',
        'mktemp -p src /XXX || cp a.log new.txt',
    ],
    'truncate': [
        'truncate -s 5 a.log ./a.log new ./new',
        'truncate -s -9 b.log hard.log',
        'truncate -s +9 a.log src/../a.log',
        "truncate -s '<9' a.log new",
        "truncate -s '>999999' a.log new",
        'truncate -s /9 a.log',
        'truncate -s %7K a.log',
        'truncate -s 0 link.txt chain notes.txt',
        'truncate -s 0 lost nowhere',
        'truncate -s 0 src new || cp a.log new.txt',
        'truncate -cs 0 new nodir/x && cp a.log new.txt',
        'truncate -cs 0 a.log/x || cp a.log new.txt',
        'truncate -r a.log b.log new',
        'truncate -r a.log -s 5 b.log || cp a.log new.txt',
        'truncate -r a.log -s +5 b.log',
        'truncate -s 010 a.log',
        'truncate -s 0x1 a.log || cp a.log new.txt',
        'truncate -s /0 a.log || cp a.log new.txt',
        'truncate a.log || cp a.log new.txt',
        'truncate -s 0 a.log; echo hi >> b.log',
        'truncate -s 1MB a.log',
        'truncate -s K a.log',
        "truncate -s 7 'x[$(touch pwned)]' a.log './x[$(touch pwned)]'",
    ],
    'in front': [  # words that stand before the command, or hold it
        'builtin mv a.log c.log',
        'builtin mv a.log c.log || cp b.log new.txt',
        'builtin mv a.log c.log > b.log',
        'builtin cd src && mv a.log c.log',
        'env cd src; mv a.log c.log',
        'nohup cd src && mv a.log c.log',
        'command cd src && mv a.log c.log',
        '$move c.log',
        '$move b.log docs',
        '$none mv a.log c.log',
    ],
    'silence': [  # showing nothing must mean that nothing changes
        'sort notes.txt',
        'sort -k 1 -t , notes.txt | uniq -c',
        "awk '{print $1}' a.log",
        'sed s/a/b/ notes.txt',
        'cat a.log | sort | uniq > b.log',
        'echo $((1 + 2)) > b.log',
        'cat <<< hi > b.log',
    ],
    'no words': [  # a command with nothing after it, which mostly is an error
        *(f'{c} {then} cp a.log new.txt' for c in ('mv', 'cp', 'chmod', 'sed', 'tar', 'git', 'kill', 'dd', 'tee', 'find') for then in ('&&', '||')),
    ],
    'dd': [
        'dd if=closed of=new.img',
        'dd if=closed of=a.log',
        'dd if=src of=a.log || cp b.log new.txt',
        'dd if=src of=/dev/null || cp b.log new.txt',
        'dd if=nofile || cp b.log new.txt',
        'dd if=src of=a.log count=0',
        'dd of=link.txt if=a.log',
    ],
    'tee': [
        'echo hi | tee a.log ./a.log',
        'echo hi | tee -a notes.txt link.txt',
        'echo hi | tee new/. new',
        'echo hi | tee nodir/../docs/new docs/new',
        'echo hi | tee docs/new nodir/../docs/new nodir/x',
    ],
    'tar': [
        'tar xwf more.tar --strip-components=9 src',  # nothing is left of any name, so it doesn't ask
        'tar cwf new.tar -C nodir notes.txt || cp a.log new.txt',
        *['sudo tar xUf dot.tar --no-same-owner ./-dir/in'] * bool(OURS),  # it belongs to root then
        'nohup tar c a.log',  # no screen there, so tar writes it
        'tar chf lost --backup a.log',
        'tar chf link.txt --backup a.log',
        'tar Af t.tar more.tar -S -H ustar || cp a.log new.txt',
        'tar Af t.tar more.tar -o -S && cp a.log new.txt',
        'tar rf new.tar -S -H v7 || cp a.log new.txt',  # wrong options count without names too
        'tar rf new.tar -o -S docs && cp a.log new.txt',  # with -c these two don't go together
        'tar -C docs -xf t.tar -C img',
        'tar -C docs -xf t.tar -C docs',
        'tar --directory=other --file=t.tar -C docs --extract',
        'tar -tf t.tar -x || cp a.log new.txt',
        'tar cf a.log notes.txt b.log',
        'tar cf old.tar nofile || cp a.log new.txt',
        'tar cf a.log || cp a.log new.txt',
        'tar cf a.log --mode=zzz b.log || cp a.log new.txt',
        'tar cf a.log -T nofile || cp a.log new.txt',
        'tar -cfz a.tgz src',
        'tar cf t.tar.lz -a src || cp a.log new.txt',
        'tar cf lost src',
        'tar cf link.txt src',
        'tar cf - src > a.log',
        'tar cf a.log src --backup',
        'tar -c -f a.log -C src main.c -C ../docs notes.txt && cp b.log new.txt',
        'tar rf t.tar b.log && cp a.log new.txt',
        'tar rf new.tar b.log',
        'tar rf t.tgz b.log || cp a.log new.txt',
        'tar uf t.tar a.log src',
        'tar Af t.tar more.tar',
        'tar cf new.tar -- --occurrence a.log',
        'tar cf new.tar a.log -- --clamp-mtime "x -P" -Kx || cp a.log new.txt',
        'tar rf t.tar -- --occurrence a.log -Kx',
        'tar xf t.tar --newer-mtime=2001-01-01 && cp a.log new.txt',
        'tar xf t.tar -N 2030-01-01',
        'tar cwf new.tar nofile',
        'tar Awf t.tar nofile',
        'tar AWf t.tar more.tar',
        'tar rwf t.tar -C src',
        'tar -rf new.tar --clamp-mtime || cp a.log new.txt',
        'tar c src || cp a.log new.txt',
        'tar Awf t.tar more.tar',
        'tar df t.tar -g new.snar',
        'tar -uf new.tar --unquote || cp a.log new.txt',
        'tar -rf new.tar --unquote && cp a.log new.txt',
        'tar --delete -- -ft.tar src || cp a.log new.txt',
        'tar fxU t.tar --no-overwrite-dir --help || cp a.log new.txt',
        'tar cxf t.tar --help || cp a.log new.txt',
        'tar rf t.tar a.log -C src && cp a.log new.txt',
        'tar uf t.tar a.log -C src || cp a.log new.txt',
        "tar rf t.tar src --exclude='*.c'",
        "tar uf t.tar src --exclude='*.c' || cp a.log new.txt",
        'tar cf new.tar -z -I gzip src && cp a.log new.txt',
        'tar cgf new.snar new.tar -N 2020-01-01 src || cp a.log new.txt',
        'tar --delete -f t.tar src && cp a.log new.txt',
        'tar --delete -f t.tar nofile || cp a.log new.txt',
        'tar tf t.tar --index-file=a.log',
        'tar xf t.tar src/main.c',
        'tar xf t.tar src/inc/a.h -C empty',
        'tar xf t.tar -C empty docs/img/logo.png',
        'tar xf t.tar nofile || cp a.log new.txt',
        'tar xf t.tar --strip-components=1',
        'tar xf t.tar --strip 1 -C empty',
        'tar xkf t.tar || cp a.log new.txt',
        'tar xf t.tar --skip-old-files && cp a.log new.txt',
        'tar xf t.tar --backup',
        'tar xf more.tar --backup=numbered a.log --occurrence=1',
        'tar xf more.tar && cp b.log new.txt',
        'tar xf dot.tar && cp b.log new.txt',
        'tar xf dot.tar --keep-directory-symlink',
        'tar xf dot.tar -C other',
        'tar xf dot.tar --strip-components=2',
        'tar xf t.tar --one-top-level',
        'tar xf t.tar --one-top-level=src',
        'tar xf t.tar --one-top-level=top -C other src/ src',
        'tar rf new.tar --occurrence || cp a.log new.txt',
        'tar xf t.tar --one-top-level -P || cp a.log new.txt',
        'tar cf new --one-top-level a.log || cp a.log new.txt',
        'tar xf dot.tar --overwrite',
        'tar xzf t.tar || cp a.log new.txt',
        'tar xz < t.tgz',
        'tar x < t.tgz || cp a.log new.txt',
        'tar xf t.tar -O a.log',
        'tar xwf t.tar a.log',
        'tar --help -cf a.log src',
        'tar xf notes.txt || cp a.log new.txt',
        'tar xf src || cp a.log new.txt',
        "tar xf t.tar --wildcards '*.h'",
        "tar xf t.tar '*.h' || cp a.log new.txt",
    ],
    'git': [
        'git reset --hard -- HEAD',
        'git reset --hard -q HEAD --',
        'git checkout -- link src',
        'git checkout -- src nofile',
        'git restore src docs/notes.txt docs',
    ],
    'redir': [
        "sed 'w a.log' b.log | cat > a.log",  # two parts write the same file, which is one file all the same
        "sed -E 'w a.log' b.log | cat >> a.log",
        'cp b.log a.log | cat >> ./a.log',
        'tee a.log < b.log | cat > a.log',
        'tee new.txt < b.log | cat >> new.txt',
        'cat b.log >> a.log | cat >> a.log',
        'echo hi > new.txt; echo ho >> ./new.txt',
        'cp a.log new < nofile',
        'cat a.log > new < nofile',
        'cat < new > a.log > new',
        'echo hi > new < ./new',
        '< nofile cat a.log > new',
        'cat < closed > b.log',
        'echo hi > b.log > nodir/x',
        'echo hi >> new 2> src',
        'echo hi > new 2> ./new',
        'echo hi >> b.log 2>> b.log',
        'echo hi > notes.txt 2> link.txt',
        'mv b.log new 2>> nodir/x > a.log',
    ],
}
KNOWN_REMOVALS = {
    'gzip': [
        'gzip a.log b.log && cp notes.txt new.txt',
        'gzip a.log a.log || cp b.log new.txt',
        'gzip -f a.log && cp b.log new.txt',
        'gzip -r src docs',
        'gzip link.txt || cp a.log new.txt',
        'gzip new.gz || cp a.log new.txt',
        'gzip -n draft.txt > build/a.log.zst',
        'gzip -c nofile > new.out || cp a.log new.txt',
        'gunzip -l twice.tgz || cp a.log new.txt',
        'gzip -dc dead.gz > new.out || cp a.log new.txt',
        'gzip -dc cut.gz > new.out || cp a.log new.txt',
        'gzip -t no.gz || cp a.log new.txt',
        'gzip -l new.gz && cp a.log new.txt',
        'cat a.log | gzip > new.out && cp a.log new.txt',
        'gzip -kS .x a.log -- -odd',
        'gzip -d two.gz || cp a.log new.txt',
    ],
    'gunzip': ['gunzip way.gz || cp a.log new.txt', 'gunzip two || cp a.log new.txt', 'gunzip -f way.gz two.gz', 'gunzip full.gz || cp a.log new.txt'],
    'bzip2': ['bzip2 a.log b.log', 'bzip2 -dk new.bz2 && cp a.log new.txt', 'bzip2 -c a.log || cp b.log new.txt', 'bzip2 -d cut.bz2 || cp a.log new.txt', 'bzip2 -f a.log'],
    'bunzip2': ['bunzip2 new.bz2 src/b.log.bz2 && cp a.log new.txt'],
    'xz': ['xz a.log notes.txt || cp b.log new.txt', 'xz -d src/b.log.xz', 'xz -dk new.xz a.log.lzma', 'xz -c a.log || cp b.log new.txt', 'xz -l new.xz && cp a.log new.txt', 'xz -F lzma -k notes.txt', 'xz src || cp a.log new.txt'],
    'unxz': ['unxz -k new.xz', 'unxz way.xz || cp a.log new.txt'],
    'zstd': ['zstd -d -f odd.gz && cp a.log new.txt', 'zstd -dk new.gz && cp a.log new.txt', 'zstd -dk new.xz || cp a.log new.txt', 'zstd a.log', 'zstd --rm b.log', 'zstd -f --rm a.log', 'zstd -d new.zst src/b.log.zst', 'zstd -o new a.log', 'zstd nofile || cp a.log new.txt', 'zstd -q a.log || cp b.log new.txt'],
    'unzstd': ['unzstd full.zst || cp a.log new.txt', 'unzstd new.zst', 'unzstd cut.zst || cp a.log new.txt', 'unzstd link.zst || cp a.log new.txt'],
    'unzip': [
        'unzip -o t.zip',
        'unzip t',
        'unzip -n all.zip',
        'unzip -o all.zip src/inc/ -x nofile && cp a.log new.txt',
        'unzip more.zip -d new -x nofile || cp a.log new.txt',
        'unzip -d new more.zip -d other || cp a.log new.txt',
        'unzip -q no.zip a.log -d new',
        'unzip -o -d new a.log || cp b.log new.txt',
        'unzip -d new t.zip nofile || cp a.log new.txt',
        'unzip -oj t.zip "src/*" -x "*.h"',
        'unzip -o t.zip a.log -x -j',
        'unzip -fo t.zip',
        'unzip -T a.log',
        'unzip -lT t.zip',
        'unzip -d src -d docs t.zip || cp a.log new.txt',
        'unzip -tu t.zip || cp a.log new.txt',
        'unzip -fp t.zip || cp a.log new.txt',
        'unzip -T t.zip',
        'unzip -uo t.zip',
        'unzip -o t.zip -d a.log || cp b.log new.txt',
        'unzip -o t.zip -d nodir/x || cp b.log new.txt',
        'unzip -o more.zip -d link',
        'unzip -o more.zip -- -odd',
        'unzip -p t.zip a.log > new.out',
        'unzip cut.zip || cp a.log new.txt',
        'unzip t.zip more.zip || cp a.log new.txt',
    ],
    'zip': [
        'zip new a.log b.log && cp a.log new.txt',
        'zip -r new src nofile && cp a.log new.txt',
        'zip new nofile || cp a.log new.txt',
        'zip - nofile > new.out || cp a.log new.txt',
        'zip -g - a.log > new.out || cp b.log new.txt',
        'zip -qr - src > new.out && cp a.log new.txt',
        'zip -Df t.zip',
        'zip -f t.zip',
        'zip -u t.zip a.log notes.txt b.log',
        'zip -d t.zip "src/*"',
        'zip -d t.zip nofile || cp a.log new.txt',
        'zip -rm new src docs/notes.txt',
        'zip -rmD new src',
        'zip -mD new docs/* docs//',
        'zip -m new a.log link.txt ./b.log',
        'zip -m new a.log a.log src/../a.log',
        'zip -rym new src -x "*.h"',
        'zip -rm src/new src',
        'zip t.zip --out new',
        'zip t.zip -O a.log',
        'zip way.zip b.log',
        'zip twin.zip b.log',
        'zip no.zip a.log || cp a.log new.txt',
        'zip nodir/x a.log || cp a.log new.txt',
        'zip -Tr t.zip nofile',
        'zip new a.log ~+/shut.txt || cp a.log new.txt',
        'zip new a.log shut.txt || cp a.log new.txt',
        'zip -s 0 t.zip b.log || cp a.log new.txt',
        'zip -s 0 t.zip --out new',
        'zip -s 0 -g new a.log || cp a.log new.txt',
        'zip -m -O new t.zip',
        'zip -sc new a.log || cp a.log new.txt',
        'zip -h -Y && cp a.log new.txt',
        'zip -df t.zip a.log || cp a.log new.txt',
        'zip -Y new a.log || cp a.log new.txt',
    ],
    'tar that deletes': [
        'tar cf new.tar closed ~+/closed --remove-files || cp a.log new.txt',
        'tar cf new.tar --remove-files src && cp a.log new.txt',
        'tar cf src/new.tar --remove-files src || cp a.log new.txt',
        "tar cf new.tar --remove-files --exclude='*.h' src || cp a.log new.txt",
        'tar cf new.tar --remove-files -C docs notes.txt img',
        'tar cf new.tar --remove-files a.log ./a.log link',
        'tar cf new.tar --remove-files ~+/src/inc docs',
        'tar cf new.tar --remove-files -- -odd -dir',
        'tar rf t.tar --remove-files docs',
        'tar xUf t.tar || cp a.log new.txt',
        'tar xUf dot.tar',
        'tar xf t.tar --recursive-unlink && cp b.log new.txt',
        'tar xf t.tar --recursive-unlink src/inc',
        'tar xf more.tar --recursive-unlink',
        'sudo tar xf t.tar --numeric-owner',  # sudo is only in the containers
        'tar xf more.tar -C link --recursive-unlink',
    ],
    'rmdir': [
        'rmdir empty/inside',
        'rmdir empty/inside empty',
        'rmdir empty empty/inside || cp a.log new.txt',
        'rmdir -p empty/inside',
        'rmdir -p ./empty/inside || cp a.log new.txt',
        'rmdir -p -- -dir/in',
        'rmdir -p -- -dir/in -dir/x || cp a.log new.txt',
        'rmdir -p docs/img || cp a.log new.txt',
        'rmdir --ignore-fail-on-non-empty docs && cp a.log new.txt',
        'rmdir docs || cp a.log new.txt',
        'rmdir a.log || cp a.log new.txt',
        'rmdir link || cp a.log new.txt',
        'rmdir link/ || cp a.log new.txt',
        'rmdir empty/inside/. || cp a.log new.txt',
        'rmdir empty/inside empty/inside || cp a.log new.txt',
        'rmdir nofile || cp a.log new.txt',
        'rmdir -p other/empty/inside || cp a.log new.txt',
        'rmdir || cp a.log new.txt',
    ],
    'unlink': [
        'unlink a.log',
        'unlink link',
        'unlink lost',
        'unlink -- -odd',
        'unlink -odd || cp a.log new.txt',
        'unlink link/ || cp a.log new.txt',
        'unlink src || cp a.log new.txt',
        'unlink a.log b.log || cp a.log new.txt',
        'unlink nofile || cp a.log new.txt',
        'unlink || cp a.log new.txt',
    ],
    'shred': [
        'shred a.log',
        'shred -u a.log',
        'shred -u a.log a.log || cp b.log new.txt',
        'shred a.log ./a.log',
        'shred -n0 a.log',
        'shred -n0 -z a.log',
        'shred -n0 -u a.log',
        'shred -s0 a.log',
        'shred -s 5 a.log',
        'shred other/a.log',
        'shred -s 5 other/a.log',
        'shred link.txt',
        'shred -u link.txt',
        'shred -u link.txt notes.txt',
        'shred -u hard.log',
        'shred src || cp a.log new.txt',
        'shred nofile a.log || cp a.log new.txt',
        'shred lost || cp a.log new.txt',
        'shred closed || cp a.log new.txt',
        'shred -fu closed && cp a.log new.txt',
        'shred -n x a.log || cp a.log new.txt',
        'shred --remove=wipe --random-source=/dev/zero a.log',
        'shred --random-source=nofile a.log || cp a.log new.txt',
        'shred || cp a.log new.txt',
    ],
    'no words with rm': ['rm && cp a.log new.txt', 'rm || cp a.log new.txt'],
    'find': [
        "find . -name '*.log' -delete -quit",
        'find empty -empty -delete',
        'find empty -empty -delete -type f',
        'find empty -type d -empty -delete && cp a.log new.txt',
        'find src -xtype f -delete',
        'find -L src -delete',
        'find src -type f -delete -ls',
        'find src -links 1 -type f -delete',
        'find src -fprint new.txt',
        'find src -fprint new.txt && cp a.log b.log',
        'find nofile && cp a.log new.txt',
        'find nofile --help && cp a.log new.txt',
        'find src -delete -delete',
        'find src// -delete',
        'find ./ -maxdepth 1 -empty -delete || cp a.log new.txt',
        'cd empty/inside && find ./ -empty -delete || cp ../../a.log new.txt',
        'find nofile -fprint a.log',
        'find a.log new.txt -fls new.txt || cp a.log after',  # find makes new.txt before it looks for it
        'find ./new.txt -fprint new.txt && cp a.log after',
        'find new.txt nofile -fprint new.txt || cp a.log after',
        'find new.txt/ -fprint new.txt || cp a.log after',
        "find src -name '*.c' -fprintf docs/new.txt '%p' -delete",
        'find src -fprint new.txt -fprint0 nodir/x',
        'find src -fls docs',
        'find src -fprint /dev/stdout',
        'find . -delete -version',
        'find -D help . -delete',
        'find src -name || cp a.log new.txt',
        'find . -name a.log b.log -delete || cp a.log new.txt',
        'find -- src -delete',
        "find . -delete -name '*.log'",
        "find src -type f -delete -name '*.c'",
        "find . -name '*.log' -delete -o -name '*.txt' -delete",
        "find . -name '*.log' -o -name '*.txt' -delete",
        'find src -not -delete',
        'find src -name inc -prune -o -delete',
        'find src -depth -name inc -prune -o -delete',
        'find src -name -delete',
        'find . -type f -writable -delete',
        "find . -name '*.log' -delete -print -name x -o -type f",
        'find src -name -prune -o -type f -delete',
        "find src -name '*.log' -print0 -delete -printf '%p\\n'",
        'find build -empty -type f -delete',
        'find ./ -delete',
        'find link/ -delete',
        'find src -maxdepth 1 -delete',
        'find src docs -delete',
        'rm -r build; find src -delete',
        'find nofile -delete && cp a.log new.txt',
        "find . -name src -delete && cp a.log new.txt",
        "find src -name '*.c' -delete < nofile",
    ],
    'clean': [
        'git clean -f',
        'git clean -f nest',
        'git clean -fd',
        'git clean -ffd',
        'git clean -f -d --force',
        'git clean -qffdx nest',
        'git clean -d',
        'git clean -fx',
        'git clean -fdx',
        'git clean -X -f',
        'git clean -fdX src',
        'git clean -d' + FREE,
        'git clean' + FREE,
    ],
    'rm': [
        'rm --interactive=no a.log',
        'rm --inter=y a.log',
        'rm --rec src',
        'rm --no-p / || cp a.log new.txt',
        'rm --interactive=x a.log || cp b.log new.txt',
        'rm --preserve-root=all -r src',
        'rm --preserve-root=x a.log || cp b.log new.txt',
        'rm -d src/inc/* src/inc',
        'rm -d src/inc src/inc/*',
        'rm -d src/inc/a.h ./src/inc/',
        'rm -d link/inc/a.h src/inc',
        'rm -r src ./src build/',
        'rm a.log src/../a.log && cp b.log new.txt',
        'rm -d docs/img/* docs/img docs/notes.txt docs',
        'rm -d build/a.log build',
        'rm -d empty/inside empty',
        'rm -I a.log',
        'rm -I a.log b.log notes.txt',
        'rm -I a.log b.log notes.txt draft.txt',
        'rm -I a.log b.log notes.txt nofile',
        'rm -rI src',
        'rm --interactive=once -r src',
        'rm --interactive=never -r src',
        'rm -i a.log',
        'rm -i src',
        'rm -i -f a.log',
        'rm -fi a.log nofile',
        'rm -Ii a.log',
        'rm -iI a.log',
        'rm -f -i nofile || cp a.log new.txt',
        'rm -v || cp a.log new.txt',
        'rm -fd nodir/. || cp a.log new.txt',
        'rm a.log < nofile',
        'rm a.log > new < src',
        'rm a.log 2> nodir/x',
        'rm -r link/',
        'rm -r link/ || cp a.log new.txt',
        'rm -rf link/ && cp a.log new.txt',
        'rm -rf link// && cp a.log new.txt',
        'rm -ri link/',
        'rm -rI link/',
        'rm -r chain/ || cp a.log new.txt',
        'rm -rf chain/ && cp a.log new.txt',
        'rm link/ || cp a.log new.txt',
        'rm -f link/ || cp a.log new.txt',
        'rm -d link/ || cp a.log new.txt',
        'rm link/ a.log',
        'rm -r src/inc src/inc/. || cp a.log new.txt',
        'rm -rf src/inc/. src/inc || cp a.log new.txt',
        'rm -rf src . || cp a.log new.txt',
        'rm -rf a.log src/. || cp b.log new.txt',
        'rm -d empty/inside/. || cp a.log new.txt',
        'rm -f src/. || cp a.log new.txt',
        'rm -rf empty/inside/. || cp a.log new.txt',
        'rm -r src/.// || cp a.log new.txt',
        'rm -fd empty/inside/.. || cp a.log new.txt',
    ],
}
KNOWN_DECLINED = {  # And these get no preview, because the answer isn't clear
    'silence': ['echo $(uniq a.log new.txt) >> nodir/x', 'x=$(uniq a.log new.txt) > nodir/x', 'cat <(uniq a.log new.txt) < nofile'],  # the part inside runs first, and then bash can't open the file
    'zstd': ['zstd -df way.zst > new.zst || cp a.log new.txt', 'zstd -kD way.gz a.log > new.gz || cp b.log new.txt', 'zstd -b1 -d new.zst', 'zstd -dr way.zst && cp a.log new.txt', 'zstd -D b.log a.log b.log', 'zstd -c < no.zst || cp a.log new.txt', 'cat no.zst | zstdmt -dq && cp a.log new.txt', 'zstd full notes.txt', 'zstd -f two', 'zstd -df link/.tzst', 'zstd --rm -c a.log', 'zstd --rm -o new a.log b.log', 'zstd -f -o lost a.log'],
    'gunzip': ['gunzip -fk way.gz > new.gz || cp a.log new.txt', 'gunzip -t second.gz > two.gz && cp a.log new.txt', 'gunzip -fk second > two.gz', 'gunzip -k new > ./new.gz', 'gunzip -k link/..gz', 'gunzip box.gz', 'gunzip -r box2 && cp a.log new.txt', 'gunzip new.gz new', 'gunzip -q tail.gz', 'gunzip -r new.gz . && cp a.log new.txt', 'gunzip -rt a.log && cp a.log new.txt', 'gunzip -t nofile - && cp a.log new.txt'],
    'bunzip2': ['bunzip2 new.bz2 no.bz2'],
    'bzip2': ['bzip2 -t way.bz2 > new.bz2 || cp a.log new.txt', 'bzip2 -V a.log', 'bzip2 -Vx && cp a.log new.txt', 'bzip2 -Vx a.log && cp a.log new.txt', 'bzip2 --license && cp a.log new.txt'],
    'xz': ['xz -dcQ src || cp a.log new.txt', 'xz -l way.xz > new.xz || cp a.log new.txt', 'xz -dk new.xz new.lzma', 'cat a.log | xz -q - && cp a.log new.txt', 'cat no.xz | xz -d > new.out && cp a.log new.txt'],
    'gzip': ['gzip -rf link src', 'gzip -L -i a.log && cp a.log new.txt', 'gzip -r src/main.c src || cp a.log new.txt', 'gzip -d new.gz cut.gz', 'gzip --lzw a.log'],
    'unzip': ['unzip -o way > t.zip || cp a.log new.txt', 'unzip -l twin2.zip > twin.zip || cp a.log new.txt', 'unzip -P x -P y t.zip', 'unzip -T t.zip nofile', 'unzip -M all.zip -d new', 'unzip -Z1 more.zip nofile && cp a.log new.txt', 'unzip -v no.zip && cp a.log new.txt', 'unzip -l t.zip nofile && cp a.log new.txt', 'unzip pass.zip', 'unzip t.zip a.log -d new b.log', 'unzip t.zip -x a.log -d new -x b.log', 'unzip -f t.zip -d new', 'unzip -L t.zip', 'unzip "*.zip"'],
    'zip': ["zip -jr all.zip 'empty/*' empty/. && cp a.log new.txt", 'zip -u t.zip a.log > a.log && cp b.log new.txt', 'zip -ur t.zip src > b.log || cp a.log new.txt', 'zip twin2.zip a.log > twin.zip || cp a.log new.txt', 'zip way b.log > t.zip || cp a.log new.txt', 'zip -y new link/ src/../link', 'zip -ed t.zip nofile', 'zip -sf -m t.zip a.log', 'zip -Td t.zip "*"', 'zip -T new shut.txt', 'zip -P x -T new a.log', 'zip -f -k t.zip', 'zip -O new -tt 2001-01-01 t.zip', 'zip -s 0 new.x a.log', 'zip -T lost.zip && cp a.log new.txt', 'zip -f -j t.zip', 'zip new -dir/x app.log', 'zip t.zip nofile -T || cp a.log new.txt', 'zip -FS t.zip a.log', 'zip -um t.zip a.log', 'zip -jm new a.log', 'zip -rm - src > new.out', 'zip -TT true -T new a.log', 'zip new -@', 'zip -s 1m new a.log', 'zip lost.zip a.log', 'zip -F t.zip --out new'],
    'install': ['install -C -p a.log b.log', 'install -s a.log new', 'install -s nofile a.log -t docs', 'install -s --strip-program=x a.log new', 'install -d -m g=u src',
                'install -d -m 600 .', 'install -d -m 600 src src/.', 'install -d -m 600 src link/inc', 'install -d -m 600 new src/../new/deep new/x', 'install -d -m u=r src/../nodir nodir/x',
                'install -C a.log other/a.log docs', 'install -C notes.txt ./notes.txt build'],
    'ln': ['ln -sb a.log src/a.log docs', 'ln -s build/main.o ~+/build src', 'ln --backup=simple kept/a.log kept/a.log~ src', 'ln --backup=simple kept/a.log~ kept/a.log src'],
    'shred': ['shred -', 'shred --random-source=a.log b.log', 'shred /dev/null', 'shred -s 1e9 a.log', 'shred -n0 -u hard.log'],
    'rmdir': ['rmdir empty/inside empty/inside/..'],
    'sed': [
        'sed -i 1d a.log a.log',
        'sed -i 1d a.log ./a.log',
        'sed -i 1d src/main.c link/main.c',
        'sed -i.bak 1d a.log a.log.bak',
        'sed -i.log 1d x x.log',
        'sed -i.bak 1d a.log.bak a.log',
        "sed -i '1e date' a.log",
        'sed 5q a.log nofile || cp a.log new.txt',
        "sed 'R src' a.log && cp a.log new.txt",
        "sed -n '$p' a.log src && cp a.log new.txt",
        "sed 's/host/date/e' a.log",
        "sed -i ':a;s/^/x/;ta' a.log",
        "sed -i 'w a.log' a.log",
        "sed -i 'r a.log' a.log b.log",
        "sed -i -e 'w new.txt' a.log --bogus",
        "sed -e 'w new.txt' -e 's/a' a.log",
        'sed -f /dev/stdin -i a.log',
        'LC_ALL=C sed -i 1d a.log',
    ],
    'mv': [
        'mv -i -b -T src src/inc', 'mv -b -T src src/main.c', 'mv --backup=numbered src src/inc -T',  # the backup is made, and then mv stops
        'mv -i --backup=t link/. src/',
        'mv -T -b src/inc src',
        'mv -T --backup=t a.log src/ || cp a.log new.txt',
        'mv -b src a.log/ || cp a.log new.txt',
        'mv --backup=numbered a.log src/a.log docs',
        'mv -n --backup=simple b.log new',
        'mv -b b.log b.log~ docs',
        'mv -u a.log src/a.log docs',
        'mv docs other/docs build',
        'mv src src/a.log docs',
        'mv -n a.log b.log && cp a.log new.txt',
        'mv -n a.log a.log || cp b.log new.txt',
        'mv src link/inc docs',
        'mv src src//inc docs',
        'mv src src/../docs/notes.txt build',
        'mv other/docs/new.txt new.txt .',
        'mv b.log new > b.log',
        'mv -i src docs other/docs build',
    ],
    'cp': [
        'cp -a -s ~+/b.log hard.log src/inc',
        'cp -rbT build a.log',
        'cp -nb a.log new',
        'cp --reflink a.log new',
        'cp --no a.log new',
        'cp --remove-destination link.txt link.txt',
        'cp -r src/. a.log docs',
        'cp --parents docs/../a.log src',
        'cp -rL other new',
        'cp -rL . new',
        'cp -f a.log lost',
        'cp -rL link src',
        'cp -r docs other/docs build',
        'cp -r docs other/docs/new.txt other',
        'cp src/main.c link/main.c docs',
        'cp src/main.c link//main.c docs',
        'cp -a link link// docs || cp a.log new.txt',
        'cp -rn docs docs/ .',
        'cp -n a.log b.log && cp a.log new.txt',
    ],
    'chown': ['chown --from=1 --from=2 3 a.log', f'chown -hHR {USER} notes.txt link.txt'],
    'chgrp': [f'chgrp -hHR {GROUP} ~+/notes.txt *.txt', f'chgrp -hR -L {GROUP} notes.txt link.txt'],
    'touch': ['touch -t 01010101 -t 01010102 a.log', 'touch -t 01010101.60 a.log'],
    'mkdir': ['mkdir -p new/../x', 'mkdir --context=x new'],
    'mktemp': ['TMPDIR=src mktemp'],
    'truncate': ['truncate -o -s 1 a.log', 'truncate -s 99T a.log', 'truncate -s 0 closed', 'truncate -s 1 -s 2 a.log'],
    'rm': [
        'rm -r link/ > src/new.txt',
        'rm -rf link link/. || cp a.log new.txt',
        'rm -f link link// && cp a.log new.txt',
        'rm -df link link/inc && cp a.log new.txt',
        'rm -r src src/../a.log',
        'rm link link/main.c',
        'rm -r src link/inc',
        'rm new > new',
        'rm -r src > src/new',
        'rm -r a.log link/',
        'rm -r link/ link',
        'rm -df link/',
        'rm -rf src/inc/ src/inc/. || cp a.log new.txt',
        'rm -rf src src/.. && cp a.log new.txt',
        'rm -fd docs/img/* docs/img/. || cp a.log new.txt',
        'rm -fd . || cp a.log new.txt',
        'rm -d -f empty/inside/.//',
        'rm -df other/empty/ || cp a.log new.txt',
        'rm -d other/empty/inside/ other/empty/',
    ],
    'find': [
        'find src ! -empty -delete',
        'find . -xtype f -delete',
        'find src src/inc -maxdepth 1 -delete',
        'find -L . -delete',
        'find . -writable -delete',
        "find . -name '*.log' -delete -true -false -o -type f",
        'find src -type f -delete -size +1k && cp a.log new.txt',
        "find . -name '*.log' -delete > found.log",
        "find . -name '*.log' -delete -fprint found.log",
        'find src -name src -type d -delete -quit',  # one folder that isn't empty: with more, the disk decides which comes first
        'find . -delete -xtype d -quit',
        'find link -follow -xtype l -delete',
        'find a.log nofile -delete -quit && cp b.log new.txt',
        'find src -fprint a.log -newer a.log -delete',
        "find src -delete -printf '%s' || cp a.log new.txt",
        "find . -name b.log -links 2 -delete",
        'find src -fprint new.txt -bogus',
        'find src -exec rm {} +',
    ],
    'redir': [
        'echo hi >> b.log > b.log',
        'cp a.log new >> ./a.log',
    ],
    'tar': [
        'tar xf t.tar > a.log',
        'tar xf t.tar -C src main.c -C ../docs notes.txt',
        'tar cf new.tar closed -C src main.c && cp a.log new.txt',  # which of the names it can't read isn't followed
        'tar czf new.tgz -C nodir a.log',
        'tar cf new.tar -V x -g snap --remove-files --wildcards a.log docs/img',  # with all of these, tar lists no folders, and deletes them all the same
        'tar cf new.tar new.txt --index-file=new.txt',  # that is there by the time it is packed
        'tar Af t.tar more.tar --index-file=more.tar',
        'tar cf src/new.tar -H posix --remove-files src notes.txt b.log draft.txt',  # src stays, and then tar forgets some of the others
        "tar xf dot.tar --one-top-level=top -C empty --exclude='*.log' -U && cp a.log new.txt",  # an error with some tars
        "tar xf dot.tar --one-top-level=top -C empty --exclude='*.log' --keep-newer-files && cp a.log new.txt",
        'tar cf lost --backup a.log',
        'tar rf t.tar --remove-files docs/notes.txt docs && cp a.log new.txt',  # in a big archive, tar calls a file that it has deleted already an error
        'tar cf new.tar --remove-files ~+/src src/* || cp a.log new.txt',  # the same folder by another name
        'tar cf link.txt --backup link.txt a.log',
        'tar cf link.txt --backup --remove-files ./link.txt a.log',
        'tar xf t.tar --one-top-level=top --strip-components=1 --recursive-unlink --exclude=notes.txt --exclude=a.log',  # Ubuntu's and Fedora's tar can't empty top then
        'tar xf t.tar --one-top-level=top -C other --occurrence src/',  # unpacks only the first file from src
        'tar xOf t.tar --one-top-level=top',  # Ubuntu's and Fedora's tar still make the folder
        'tar -i --delete -f t.tar src',  # tar 1.35 then stops with an error
        'tar xf more.tar -U -C empty --index-file=empty/a.log',  # unpacking deletes the list again
        'tar xf a:b',
        'tar cf new:1.tar src',
        'cat t.tar | tar x',
        'tar xf t.tar -I ./run.sh',
        'tar xf t.tar --to-command=cat',
        'tar Af t.tar t.tgz',
        'tar rf new.tar .//new.tar a.log',
        'tar rf new.tar -K src/main.c',  # Fedora's tar then makes no archive
        'tar xf dot.tar --one-top-level --delay-directory-restore',  # an error with Ubuntu's tar
        'tar xf t.tar -C nodir -N 2030-01-01 && cp a.log new.txt',
        'tar czf src/new.tgz --remove-files src',
        'tar cGf new.tar --remove-files src',
        'tar czf docs --remove-files a.log',  # sometimes tar deletes the files although it can't write the archive
        'tar -f new.tar --index-file=new.txt a.log',
        'tar cf new.tar --remove-files docs docs/',
        'tar xUf dot.tar -C empty && cp a.log new.txt',  # Ubuntu's and Fedora's tar call the ./ in it an error
        'tar rf t.tar x*.txt',  # Fedora's tar takes the [ in x[1].txt for a pattern
        'tar xf t.tar -K src/main.c',  # Ubuntu's tar then ignores -C
        'tar cwf new.tar.lzo --lzop src',
        'tar cf a.log --backup a.log b.log',
        'tar cWf a.log nofile',
        'tar czwf src a.log',
        'tar xf t.tar --one-top-level src',  # Ubuntu and Fedora change tar: with names and without -C, this does nothing there
        'tar cf new.tar --one-top-level a.log',  # and this stops with an error
        'tar xf dot.tar --recursive-unlink',  # and this doesn't empty the folder first
        'tar xf dot.tar --one-top-level',  # hard links in it: Ubuntu's tar makes them, Debian's reports an error
        'tar xhf dot.tar --backup=numbered',
        'tar czf nodir/x -g new.snar docs',
        'tar cf new.tar new.tar',
        'tar xf t.tar a.log --index-file=./a.log',
        'tar cf new.tar -g new.snar --remove-files docs',
        'tar cf new.tar --remove-files a.log src/../notes.txt',
        'tar cf new.tar --remove-files a.log -C docs notes.txt',
        'tar xf t.tar notes.txt --strip-components=1 --one-top-level src',
        'tar cf new.tar src --checkpoint=1 --checkpoint-action=exec=ls',
        'TAR_OPTIONS=-k tar xf t.tar',
        'tar czf src/new.tgz src && cp a.log new.txt',
        'tar rf notes.txt a.log',
    ],
    'git': [
        'git reset --hard HEAD~1 > src/main.c',
    ],
    'dd': [
        'dd if=a.log of=/dev/null conv=fsync && cp b.log new.txt',
        'dd if=a.log conv=fsync && cp b.log new.txt',
    ],
}
KNOWN_LOCKED = {  # These in a folder where notes.txt is read-only. link.txt leads to it, and chain leads to link.txt
    'chmod': ['chmod 600 notes.txt', 'chmod -R 700 notes.txt docs'],  # its owner may, also without the right to write
    'cp': ['cp -f a.log link.txt', 'cp --force -d a.log link.txt && cp a.log new.txt', 'cp -rf a.log chain', 'cp -f a.log notes.txt'],
    'redir': ['echo hi >> notes.txt', 'mv a.log new.txt > notes.txt', 'mv b.log new.txt &>> notes.txt && rm a.log', 'sudo rm a.log > notes.txt || cp b.log new.txt'],
}
KNOWN_STRAY = {  # coreutils 9.1 puts these backups into the folder you are in, so they are declined there and right everywhere else
    'mv': ['mv --backup=simple notes.txt docs', 'mv --backup=never -t docs notes.txt'],
    'cp': ['cp --backup=simple notes.txt docs/', 'cp -r --backup=simple -S .x a.log docs other'],
    'install': ['install -t docs --backup=simple nofile notes.txt'],
}
KNOWN_MIXED = {  # coreutils 9.3 and 9.4 let --update=... undo an earlier -i, so these are declined there and right everywhere else, or too old
    'mv': ['mv -i --update=none src/. docs', 'mv -i --update=all a.log b.log', 'mv -n --update=none-fail nofile docs src'],
    'cp': ['cp -i --update=older a.log b.log src', 'cp --update=none -n -i a.log b.log || cp a.log new.txt'],
}
KNOWN_SHUT = {  # And these in a folder where build is read-only
    'zip': ['zip -rmD new build/*', 'zip -m new build/a.log b.log'],
    'mv': ['mv build/tmp// docs', 'mv build/tmp// build/tmp .'],
    'sed': ['sed -i s/zzz/y/ build/a.log || cp a.log new.txt'],
    'tar': [
        'tar xf dot.tar --recursive-unlink ./build/tmp',
    ],
}
KNOWN_SHUT_COPY = {  # Also with build read-only. cp --parents makes the copy of build read-only too, as soon as the first file is in it
    'cp': [
        'cp --parents build/main.o build/out.o docs || cp a.log new.txt',
        'cp -l --path build/*.o docs',
        'cp -rp --parents build/a.log build/tmp nofile docs',
        'cp --parents build/nofile build/a.log docs || cp a.log new.txt',
        'cp --parents build/nodir/x build/a.log src/a.log build/out.o build/main.o docs',  # the first one stops too early for that
        'cp --parents --no-preserve=mode build/main.o build/out.o docs || cp a.log new.txt',
        'cp --parents $PWD/build/main.o $PWD/build/out.o docs || cp a.log new.txt',
        'cp --parents build/main.o docs && cp a.log new.txt',
    ],
}
KNOWN_KEPT_DOCS = {'cp': ['cp -a --parents docs/img docs/notes.txt other && cp a.log new.txt']}  # here cp makes no folder on the way, so it leaves other/docs alone
KNOWN_SHUT_DOCS = {'cp': ['cp -p --parents docs/img/logo.png docs/notes.txt other']}  # other/docs is there, and -p makes it read-only like docs
KNOWN_BEHIND = {
    'install': ['sudo install -o nobody -d docs docs/new/x', 'sudo install -g 100 -m 755 -d src//', 'sudo install -d -o root src && cp a.log new.txt'],  # the owner of a folder that is there changes too
    'zip': ['doas zip -m a.log docs b.log'],
    'bzip2': ['sudo bzip2 -df lost.bz2 || cp a.log new.txt', "su -c 'bzip2 -df lost.bz2 new.bz2'"],  # lost leads nowhere, and even root's bzip2 doesn't replace that
    'mktemp': ["su -c 'mktemp new.XXXX --tmpdir -p src -t'", "su -c 'mktemp -p docs new.XXXX'"],  # Behind sudo and the like, or in another shell. Each is filed under the command it runs
    'rm': [
        'sudo cd src; rm *.log',
        "sudo bash -c 'cd src && rm a.log; rm main.c'",  # two folders in one line
        "sudo bash -c 'rm -f $gone a.log && rm b.log'",
        "bash -c 'rm *.log'",
        "sh -c 'rm *.log && echo hi > after'",
        "su -c 'rm $V'",  # su passes your variables on, and sudo doesn't
        'sudo -s rm a.log "my file.txt"',
        'sudo env rm a.log',
        'sudo -nu root -- rm a.log',
        'sudo time rm a.log || echo hi > after',
        "sudo bash -c 'sudo -u root rm a.log' && rm b.log",
        "doas sh -c 'rm a.log' > new.txt",
        "pkexec --keep-cwd rm -r src",
    ],
    'redir': ["sudo sh -c 'echo hi > a.log'", "su -c 'cat a.log >> b.log'", "bash -c 'echo hi > a.log' > b.log"],
    'cp': ['sudo p=b.log cp a.log new.txt', 'doas p=b.log cp a.log new.txt', 'command p=b.log cp a.log new.txt || cp a.log z', 'nohup p=b.log cp a.log new.txt || cp a.log z', 'sudo env p=b.log cp a.log new.txt', 'command env p=b.log cp a.log new.txt'],
    'mv': ['doas mv a.log src', "sudo bash -c 'mv a.log src; cd build; mv a.log new'"],
}
KNOWN_BEHIND_DECLINED = {
    'rm': [
        "bash -c 'rm a.log' > a.log",
        "sh -c 'rm -r link/' > src/new.txt",  # rm empties src, with the file that > has just made
        "bash -c 'rm nofile' > nofile",  # the > makes it first, and then there is something to delete
        "su -c '! rm nofile && cp b.log new.txt' > nofile",
        "sudo bash -c 'rm -r src' > src/new.txt",
        'su - -c \'rm ~+/a.log\'',
        'su - -c \'rm "$PWD/a.log"\'',
        "sudo bash -c 'rm $V'",
        "x=1 sudo bash -c 'rm $x'",
        "bash -c 'x=a.log; rm $x'",
        "bash -c 'rm $1' x a.log",
        "sh -c 'rm {a,b}.log'",
        "sudo bash -c 'rm /root/*'",  # we can't look in there
        'pkexec rm a.log',  # it starts in /root
        'sudo -i rm',
        "su - -c 'rm a.log'",
        'sudo -i rm a.log',
        "pkexec bash -c 'rm a.log'",
        'sudo rm -f /root/x',
        'sudo -u other rm a.log',
        "su other -c 'rm a.log'",
    ],
    'cp': ['sudo -- p=b.log cp a.log new.txt', 'sudo cp a.log /root/x', 'sudo cp a.log /root', "sudo bash -c 'cp a.log /root/x'"],
    'mv': ['sudo mv a.log /root/', "bash -c 'mv a.log new.txt' > new.txt"],
    'tar': ["sudo sh -c 'tar cf new.tar .' > new.txt"],
    'find': ["bash -c 'find . -name new.txt -delete' > new.txt", 'pkexec find -delete', 'sudo find build -writable -delete || echo hi > after', "sudo -u other bash -c 'find . -readable -type f -delete'", "su - -c 'find -name x -delete'"],
    'mkdir': ['sudo -i mkdir', 'pkexec mkdir -p'],
    'redir': ["sudo bash -c 'echo hi > /root/x'", "pkexec bash -c 'echo hi > a.log'"],
}
KNOWN_OTHERS = {  # And these in a folder where everybody may make and delete files, while the files themselves stay yours
    'gzip': ['sudo -u other gzip -f link.txt'],  # they can't get to this folder by its full path, and don't need to
    'rm': ['sudo -u other rm a.log', "sudo -u '#4321' rm a.log", "su other -c 'rm a.log && cp b.log new.txt'", 'sudo -u other rm -f a.log b.log || echo hi > after'],
    'mv': ['sudo -u other mv a.log new.txt', 'doas -u other mv -f a.log b.log'],
    'cp': ['sudo -u other cp -p --remove-destination a.log b.log && cp a.log new.txt', 'sudo -u other cp a.log new.txt', 'sudo -u other cp --remove-destination a.log b.log'],
    'sed': ['sudo -u other sed -i s/nothing/x/ a.log', 'sudo -u other sed -i 1d b.log a.log'],  # the new file belongs to other
    'mkdir': ['sudo -u other mkdir -p new/sub'],
}
KNOWN_OTHERS_DECLINED = {
    'find': ['sudo -u other find src -fprint new.txt && echo hi > after'],  # a folder that only you may open makes find fail
    'xz': ['sudo -u other xz -f a.log && echo hi > after'],  # a warning, because the new file can't get the old one's group
    'cp': ['sudo -u other cp a.log b.log'],
    'rm': ['sudo -u other rm src/main.c', 'sudo -u other rm -r src'],
    'mv': ['sudo -u other mv src docs'],
    'touch': ['sudo -u other touch -t 202001010000 - -c && cp a.log new.txt'],
}
KNOWN_SHARED = {'cp': ['sudo -u other cp --preserve=mode a.log b.log || cp a.log new.txt', 'sudo -u other cp a.log b.log && cp a.log new.txt']}  # everybody may write into b.log, but its permissions are its owner's
KNOWN_SHARED_FOLDER = {'cp': ['sudo -u other cp -rp docs/. src || cp a.log new.txt', 'sudo -u other cp -r docs/. src && cp a.log new.txt']}  # the same with src
KNOWN_UNSEEN = {  # src can't be opened, but root can: what we don't see is missing from the preview, and it says so
    'gzip': ['sudo gzip -r a.log src'],
    'find': ['sudo find . -name "*.log" -delete'],
    'rm': ['sudo rm -r src', "su -c 'rm -r src a.log'"],
}
KNOWN_UNSEEN_DECLINED = {'cp': ['sudo cp -r docs b.log src/inc', 'sudo cp a.log src/inc/new.txt'], 'ln': ['sudo ln -st src/inc a.log'], 'tar': ['sudo tar uf t.tar src', 'sudo tar rf t.tar src/main.c'],
    'unzip': ['sudo unzip -o -f t.zip', "sudo unzip -fo t.zip 'src/*.c'"], 'zip': ['sudo zip -ur t.zip src', 'sudo zip -f t.zip', 'sudo zip new src/main.c', 'sudo zip src/new.zip a.log', 'sudo zip shut.txt a.log', 'sudo zip -d shut.txt a.log']}  # root adds these, and we can't see what they are
KNOWN_SETUID = {  # a.log runs with the rights of its owner and group. Linux ends that on a write, even when nothing else changes
    'truncate': [
        "truncate -s '>1' a.log",
        'truncate -cr a.log ./a.log link.txt',
        "truncate -s '>1' --no-create .//a.log *.log",
        'truncate -s 5 a.log',
        "truncate -s '>1' b.log",
        *(["sudo truncate -s '>1' a.log", 'sudo truncate -s 5 a.log'] if OURS else []),
    ],
}
KNOWN_CLOSED = {  # And these in a folder where nobody may look inside src: what is in it only seems not to exist
    'chmod': ['chmod 600 src/main.c', 'chmod 600 src/nofile a.log'],
    'chown': ['chown 1 src/main.c'],
    'touch': ['touch src/main.c', 'touch -c src/nofile'],
    'mkdir': ['mkdir src/inc', 'mkdir -p src/inc/new'],
    'mkfifo': ['mkfifo src/new'],
    'mktemp': ['mktemp src/XXX'],
    'truncate': ['truncate -s 0 src/main.c', 'truncate -cs 0 src/nofile'],
    'mv': ['mv src/main.c new'],
    'cp': ['cp src/main.c new'],
    'tee': ['echo hi | tee src/main.c a.log', 'echo hi | sudo tee src/inc/new.txt', 'echo hi | sudo tee src/inc/a.h > /dev/null && cp a.log new.txt'],
    'dd': ['sudo dd if=a.log of=src/inc/new.txt'],
    'sed': ["sudo sed -i'src/inc/*' 1d a.log"],
    'zstd': ['sudo zstd a.log -o src/inc/new.zst', 'sudo zstd -D src/main.c a.log'],
    'unzip': ['sudo unzip t.zip -d src/inc', 'sudo unzip t.zip -d src/inc/new'],
    'zip': ['sudo zip new.zip a.log -x@src/main.c'],
    'redir': ["sudo bash -c 'echo hi > src/inc/new.txt'", "sudo bash -c 'cat < src/main.c || echo hi > after'"],
    'rm': ['rm -d src', 'sudo rm -d src', 'sudo rm -di a.log src'],
    'rmdir': ['rmdir src', 'sudo rmdir src'],
    'install': ['sudo install --backup=numbered a.log src'],
    'tar': [*['sudo -u other tar cf /tmp/new.tar src && cp a.log new.txt'] * (not A.root), 'sudo tar cf new.tar src/* && cp a.log new.txt', 'sudo tar cf new.tar a.log src/nofile || cp a.log new.txt', 'sudo tar cf new.tar --remove-files src a.log', 'sudo tar xf t.tar -C src/..', 'sudo tar xf t.tar -C src/inc', 'sudo tar cf src/inc/new.tar a.log', 'sudo tar cf new.tar -X src/main.c a.log || cp a.log new.txt'],
    'find': ['sudo find -name "*.log" -delete && cp b.log new.txt', 'find src -type d -delete', 'sudo find src docs -type d -delete'],
}
KNOWN_SETGID = {  # And these in a folder where docs has the setgid bit
    'tar': ['tar xf t.tar --no-overwrite-dir docs', 'tar xf dot.tar --no-overwrite-dir'],  # Debian's tar takes the bit off, Ubuntu's and Fedora's don't
}
KNOWN_SEEN = {  # Here the other user may look inside src and not change it, and you may not even look
    'rm': ['sudo -u other rm -rf src', 'sudo -u other rm -r src ./src || echo hi > after', "sudo -u other bash -c 'rm -rf .//src a.log && echo hi > after'"] if OURS else [],
}
KNOWN_READ = {'zip': ['sudo -u other zip new.zip a.log closed && cp b.log new.txt'] if OURS else []}  # Here the other user may read a.log and you may not, and nobody may read closed
KNOWN_OPEN = {'tar': ['sudo tar xf t.tar --no-same-permissions --no-overwrite-dir docs'] if OURS else []}  # The same where everybody may write into docs. sudo sets a umask that forbids that
KNOWN_THEIRS = {  # And these in a folder where you may look inside docs, and nobody else
    'find': ['sudo -u other find . -quit -user nobody -delete && echo hi > after', 'sudo -u other find . -name nofile -delete && echo hi > after'] if OURS else [],
    'tar': ['sudo -u other tar cf /tmp/new.tar docs/img docs && cp a.log new.txt', 'sudo -u other tar cf /tmp/new.tar --no-recursion docs && cp a.log new.txt', 'sudo -u other tar rf /tmp/new.tar --no-recursion docs && cp a.log new.txt', 'sudo -u other tar rf /tmp/new.tar --newer-mtime=2030-01-01 docs/img a.log || cp a.log new.txt'] if OURS else [],
}
KNOWN_EMPTY = {'tar': ['tar xUf dot.tar', 'tar Ufx dot.tar ./-dir/in']}  # And these where -dir/in, with nothing in it, is closed to others. tar deletes it and makes it anew
KNOWN_OPENED = {  # But this opens it, and this is refused
    'tar': ['sudo tar cf new.tar src/*', 'sudo tar cf new.tar src a.log && cp a.log new.txt', 'sudo tar cf new.tar src/* nofile || cp a.log new.txt', 'sudo tar cwf new.tar src/.'] if OURS else [],
    'chmod': ['chmod -R 700 src', 'chmod -R g=u src || cp a.log new.txt'],
    'chown': [f'chown -R {USER} src || cp a.log new.txt'],
}


ME = dict(
    LANG='C.UTF-8',
    HOME='/tmp',
    SHELL='/bin/bash',
    GIT_AUTHOR_NAME='t',
    GIT_AUTHOR_EMAIL='t@t',
    GIT_COMMITTER_NAME='t',
    GIT_COMMITTER_EMAIL='t@t',
    GIT_CONFIG_GLOBAL='/dev/null',
    **V,
)


def examples():  # the ones in the rules. What is outside their folder, or needs sudo, is asked for but not run
    for name, top in TOPS.items():
        if name in fakes.NAMES and OURS and name not in found:  # this system has no run0
            continue
        for c, rows in rules.examples(top) if (GIT or name != 'git') and (not A.only or name in A.only.split(',')) and (name not in PACKERS or name in THERE) else []:
            D = f'{TOP}/example-{len(os.listdir(TOP))}'
            os.makedirs(D)
            run = top['kind'] == '1' and not re.search(r'''sudo|~|\$\w|\.\.|(^|[\s='"<>])/(?!dev/null)''', c) and not any(' /tmp/' in r for r in rows)
            yield 'clean' if c.startswith('git clean') else name, c, D, [], [], (top['folder'], rows, run)


def sh(d, script, *a, answer='', root=False, env={}):  # the "|| exit" matters: never run a command anywhere but in its scratch folder. And no tar may fill the disk
    c = ['bash', '--norc', '-c', 'cd -- "$1" || exit\nshift\n' + ('ulimit -f 100000\n' if 'tar' in script else '') + script + '\nwait', 'x', d, *a]
    if INSIDE:
        who = ['--user', '0'] if A.root and root else []
        return subprocess.run(
            [*INSIDE[:-1], '-i', *who, *[x for k, v in (ME | env).items() for x in ('-e', f'{k}={v}')], INSIDE[-1], *(['sudo', '-E'] if root and not who else []), *c],
            capture_output=True,
            text=True,
            errors='surrogateescape',
            input=answer,
            timeout=300,
        )
    return subprocess.run(
        c,
        env=dict(PATH=os.environ['PATH'], **ME | env),
        capture_output=True,
        text=True,
        errors='surrogateescape',
        input=answer,
        timeout=300,
    )


def prepare(turn):  # everything random happens here, in order, so that a seed gives the same run again
    k, c = cmd()
    while re.search(r'\bsed\b.* (-[a-zA-Z]*u|--un)', c) and re.search(r'\bw |>>', c):  # sed -u p a.log >> a.log reads what it just wrote, and never ends
        k, c = cmd()
    D = f'{TOP}/{turn}'
    tree(D)
    edits = [R.random() < 0.6 for _ in range(2)]
    if k == 'sed':
        os.makedirs(D + '/src', exist_ok=True)
        for p, text in (('list.sed', 's/host/HOST/\n/foo/{\n  s/=/==/\n  # w nothing\n}\n'), ('src/w.sed', '#n\n/port/w ports.txt\np\n'), ('q.sed', '$!N\n4q'), ('ends', 'no line break')):
            with open(f'{D}/{p}', 'w') as f:
                f.write(text)
    if k in ('tar', 'zip', 'unzip'):
        held = LOCKED[:]
        tree(D + '-packed')
        LOCKED[:] = held
    if k in PACKERS:
        edits = [ZIPS if k in ('zip', 'unzip') else packed_files(c)]
    locked = [] if k in ('git', 'clean') else LOCKED[:]
    LOCKED.clear()
    if k in EXACT:  # some files with the setuid bit, and some of somebody else, which only root can make
        edits = []
        for _ in range(R.choice([0, 0, 1, 2])):
            p = f'{D}/{R.choice(F + S + ["src", "src/inc", "build"])}'
            if os.path.exists(p):
                locked.append((p, R.choice([0o2755, 0o700, 0o1777] if os.path.isdir(p) else [0o4755, 0o6755, 0o2755, 0o2644, 0o700])))
        for _ in range(R.choice([0, 0, 1, 2])):
            p = f'{D}/{R.choice(F + S + ["src", "src/inc", "build/tmp", "docs"])}'
            if OURS and os.path.exists(p):
                edits.append((p, R.choice(['1:1', f'1:{GROUP}', f'{USER}:1', '1:100']), R.choice(['', '', '666', '700', '4755', '2777'])))
        if OURS and k != 'mktemp' and R.random() < 0.12:
            edits.append(('root', '', ''))
    if BEHIND.match(c) and k not in ('git', 'clean'):  # what others may do depends on whose files these are
        if k not in (*EXACT, *PACKERS):
            edits = []
        if R.random() < 0.7:
            locked = [(p, os.lstat(p).st_mode & 0o7777 | (0o777 if os.path.isdir(p) else 0o666)) for p in [D, *(os.path.join(w, n) for w, ds, fs in os.walk(D) for n in ds + fs)] if not os.path.islink(p)] + locked
        edits += [(f'{D}/{p}', R.choice(['4321:4321', '4321:100', '0:0']), R.choice(['', '', '600', '640', '755'])) for p in R.sample(F + S + ['src', 'build', 'docs'], R.choice([0, 1, 3])) if os.path.exists(f'{D}/{p}')]
    return k, c, D, edits, locked, ''


def known(lines, wanted, shut='', mode=0o555, top=False):  # top: everybody may put files in the folder itself
    for k, c in [(k, c) for k in lines for c in lines[k] if (A.removals or k not in KNOWN_REMOVALS and not re.search(r'\brm ', c)) and (OURS or 'sudo ' not in c) and (not A.only or k in A.only.split(',')) and (GIT or k != 'git')]:
        if A.root and re.search('/etc/|/root|-delete && ', c):  # for others these are refused. Root would change the container itself
            continue
        D = f'{TOP}/known-{len(os.listdir(TOP))}'
        tree(D, full=True)
        if k.startswith('tar') or k in ('zip', 'unzip'):
            tree(D + '-packed', full=True)
        yield k, c, D, [] if k in EXACT else [ZIPS if k in ('zip', 'unzip') else PACKED_KNOWN] if k in PACKERS else [True, True], [(D, 0o777)] * top + [(f'{D}/{shut}', mode)] if shut else [], '' if A.root else wanted  # what stops you rarely stops root


def one(job):
    k, c, D, edits, locked, wanted = job
    if A.match:
        print('  ', D, edits, c)
    example = isinstance(wanted, tuple)
    if example:
        folder, rows, real = wanted
        made = sh(D, 'set -e\n' + folder)
        if made.returncode:
            return k, 'wrong', False, c, 'the sample folder could not be made: ' + made.stderr.strip()
    elif k in ('git', 'clean'):
        run = lambda *a: subprocess.run(a, cwd=D, env=dict(PATH=os.environ['PATH'], **ME), capture_output=True)
        run('git', 'init', '-q')
        open(D + '/.gitignore', 'w').write('*.o\n')
        run('git', 'add', '-A', 'src', 'docs', '.gitignore')
        run('git', 'commit', '-qm', '1')
        if k == 'clean':  # a repository inside this one, which only a second -f deletes, names that git writes in quotes, and files it ignores
            run('git', 'init', '-q', '--template=', 'nest')
            os.makedirs(D + '/docs', exist_ok=True)
            for p in ('nest/f', 'old.o', 'docs/old.o', 'say "hi" 5%d', 'back\\slash'):
                open(f'{D}/{p}', 'w').close()
            if FREE in c:
                run('git', 'config', 'clean.requireForce', 'false')
        two = [p for p in ('src/main.c', 'docs/notes.txt') if os.path.exists(f'{D}/{p}')]
        for p in two:
            open(f'{D}/{p}', 'a').write('second\n')
        run('git', 'add', '-A', 'src')
        run('git', 'commit', '-qm', '2', '--allow-empty')
        for p, e in zip(two, edits):
            if e:
                open(f'{D}/{p}', 'a').write('edit\n')
    if k.startswith('tar') and not example:  # archives of another tree with the same names, one with all of it, and one that has a name twice
        subprocess.run(
            """tar cf t.tar src docs notes.txt a.log 2>/dev/null; tar czf t.tgz src docs notes.txt 2>/dev/null; tar cf more.tar src 2>/dev/null
            [ -e a.log ] && echo again >> a.log && tar rf more.tar a.log src/a.log a.log 2>/dev/null
            tar cf dot.tar --exclude=./*.t* --exclude=closed . 2>/dev/null; true""",
            shell=True,
            cwd=D + '-packed',
        )
        for x in ('t.tar', 't.tgz', 'dot.tar', 'more.tar'):
            shutil.move(f'{D}-packed/{x}', f'{D}/{x}')
        open(D + '/list', 'w').write('src/main.c\nnotes.txt\n\ndocs/\n')
        open(D + '/skip', 'w').write('*.h\nutil.c\n')
    if k in PACKERS and not example:
        sh(D, edits[0].replace('"$1', f'"{D}') if k in ('zip', 'unzip') else edits[0])
    for p, m in locked:
        if os.path.exists(p):
            os.chmod(p, m)
    root = (A.root and not example or ('root', '', '') in edits) and not re.search(r'su - |pkexec (?!--keep)|run0 (?!.*(-D|--chdir))', c)  # root may see what these do in another folder, and nothing looks there
    for p, who, m in [e for e in edits if isinstance(e, tuple)]:
        if who and os.path.exists(p):  # packing may have taken it away
            subprocess.run([*INSIDE, 'sudo', 'sh', '-c', 'chown "$1" "$2"; [ ! "$3" ] || chmod "$3" "$2"', 'x', who, p, m], check=True)
    env = dict(HOME='/home/you') if example else dict(TMPDIR='./docs') if k == 'mktemp' else {}
    deep = OURS and not example and (root or k not in ('git', 'clean') and (k in EXACT and bool(edits) or k in PACKERS and "sudo " in c or bool(BEHIND.match(c))))

    if A.root and k in ('git', 'clean'):  # git refuses to work for root in a folder of somebody else
        subprocess.run([*INSIDE, 'sudo', 'chown', '-R', '0:0', D], check=True)

    def look():
        o = (root_snap if deep else snap)(D)
        if k == 'install':  # install -d . sets the permissions of the scratch folder itself
            o['.'] = ('d', '', os.lstat(D).st_mode & 0o7777)
        return o

    a = look()
    bare = f'unset {" ".join(V)}\n' if example else ''  # an example knows no names but those that are always there
    on = f'{bare}PATH={TOP}/fakes:$PATH; enable -f {PLUGIN}/bashowl.so bashowl && bashowl on {PLUGIN}/engine.bash && '
    out = sh(D, on + 'BASHOWL_RAW=1 && bashowl explain "$1"', c, root=root, env=env).stdout
    if example:
        shown = sh(D, on + 'bashowl explain "$1"', c, env=env).stdout.splitlines()
        if not rules.same(rows, shown):
            return k, 'wrong', a != look(), c, f'the example should show {rows}, but shows {shown}'
        if not real:
            return k, 'asked', a != look(), c, ''
    b = look()
    if 'something went wrong' in out:
        return k, 'wrong', a != b, c, 'the preview broke: ' + out.strip().replace('\n', ' | ')
    base = re.match(r'(?:(?:builtin|command) )?cd (\S+)', c)
    base = base[1] if base and os.path.isdir(f'{D}/{base[1]}') else ''

    swapped = [os.path.normpath(f'{D}/' + l[5:]) for l in out.splitlines() if l.startswith('over\t')]

    @functools.cache  # so that it is looked up before the command runs, which may lock a folder on the way
    def norm(x):  # one name for each file, also when the path goes through a link to a folder
        if x.endswith('/.') or k in EXACT and x.endswith('/'):  # link/. is the folder itself
            return os.path.relpath(os.path.realpath(os.path.join(D, base, x)), os.path.realpath(D))
        x = os.path.normpath(os.path.join(D, base, x))
        d, n = os.path.split(x)
        if k.startswith('tar') and any(x.startswith(s + '/') for s in swapped):  # its folder is a link only until tar replaces that
            return os.path.relpath(x, D)
        return os.path.relpath(os.path.join(os.path.realpath(d), n), os.path.realpath(D))

    names = [norm(l.split('\t')[1]) for l in out.splitlines() if l.split('\t')[0] in ('del', 'over', 'chg')]
    twice = {x for x in names if names.count(x) > 1}
    dele, made, chg, refuse, came, kept = set(), set(), set(), not out and k == 'nothing', {}, {}
    for l in out.splitlines():
        z = l.split('\t')
        if z[0] == 'del':
            dele.add(norm(z[1]))
        elif z[0] == 'make':
            made.add(norm(z[1]))
        elif z[0] in ('over', 'chg'):
            chg.add(norm(z[1]))
        elif z[0] == 'back' and k == 'sed':  # the file itself stays, with a new text
            s_, t_ = norm(z[1]), norm(z[2])
            (chg if t_ in a else made).add(t_)
            kept[t_] = s_
        elif z[0] in ('move', 'back'):  # came: what is under this name afterwards was there under that one before
            s_, t_ = norm(z[1]), norm(z[2])
            for x in [x for x in a if x == s_ or x.startswith(s_ + '/')]:
                dele.add(x)
                came[t_ + x[len(s_) :]] = x
        elif z[0] in ('why', 'blind') or l.startswith('no preview'):
            refuse = True
    # without running it: cp -rL link src, for one, makes folders inside each other until the name is too long to read back
    if refuse and wanted != 'right':
        return k, 'declined', a != b, c, out.strip().replace('\n', ' | ')
    if refuse or wanted == 'declined':
        return k, 'wrong', a != b, c, f'this should {"not " if refuse else ""}be declined: ' + out.strip()
    first = {x: os.lstat(f'{D}/{x}').st_ino for x in a if os.path.lexists(f'{D}/{x}')}
    times = lambda set_: [tuple(x) for x in json.loads(
        subprocess.run([*INSIDE[:-1], '-i', *INSIDE[-1:], 'sudo', '-E'][: 99 if deep else 0] + ['python3', '-c', TIMES, D, set_], input='\0'.join(a), capture_output=True, text=True, errors='surrogateescape', check=True).stdout)]
    was = dict(zip(a, times('1'))) if k == 'touch' else {}
    when = {x: os.lstat(f'{D}/{x}').st_ctime_ns for x in first}
    top = os.stat(D).st_mode
    if 'does not write an archive to the screen' in out or k in PACKERS:  # here its output is no screen, so give it one
        ran = sh(D, f'python3 -c {shlex.quote(SCREEN)} {shlex.quote(c)}', root=root)
    else:
        ran = sh(D, bare + c, answer='y\n' * 99, root=root, env=env)
    asked = re.search('(rm: (remove|descend into)|(mv|cp|ln): (overwrite|replace|unwritable)) ', errors := ran.stderr) or k.startswith('tar') and re.search("^(add|extract) .*\\?", ran.stdout + ran.stderr, re.M)
    if k in PACKERS:
        ran.stdout = re.sub(r'\x1b\][^\x07\x1b]*(\x07|\x1b\\)', '', ran.stdout)  # run0 tells the terminal who runs the command, on the line of the question
        asked = re.search(r'do you wish to overwrite|overwrite \(y/n\)|Proceed\? |^replace .*\[y\]es|Enter password', ran.stdout, re.M)
        errors += re.sub('^(y\r?\n)+', '', ran.stdout)[-600:]
    if k.startswith('tar') or k in PACKERS:
        same = top == os.stat(D).st_mode
        os.chmod(D, 0o755)
        written = {x for x in when if os.path.lexists(f'{D}/{x}') and os.lstat(f'{D}/{x}').st_ctime_ns != when[x]}
    then = dict(zip(a, times(''))) if k == 'touch' else {}
    e = look()
    gone = {x for x in a if x not in e}
    fresh = {x for x in e if x not in a}
    diff = {x for x in e if x in a and a[x] != e[x] and not (a[x][0] == e[x][0] == 'd' and k not in (*EXACT, 'install'))}
    if k == 'touch':  # a folder's time also changes when something new is in it
        diff = {x for x in a if was[x] != then[x] and (x in chg or not any(os.path.dirname(y) == x for y in fresh))}
        diff -= {x for x in diff - chg if a[x][0] in 'ld' and was[x][1] == then[x][1]}  # and a wildcard or a link that is followed counts as reading
    for x in [x for x in made if 'XXX' in x]:  # mktemp makes up the letters
        like = re.escape(x[: x.rindex('XXX')].rstrip('X')) + '[0-9A-Za-z]' * (len(x[: x.rindex('XXX') + 3]) - len(x[: x.rindex('XXX')].rstrip('X'))) + re.escape(x[x.rindex('XXX') + 3 :])
        made = made - {x} | {y for y in fresh if re.fullmatch(like, y)}
    if k in ('chmod', 'chown', 'chgrp') and re.search(' -[a-zA-Z]*L', c):  # the file a link leads to changes, and the preview names it by that link
        for x in [x for x in chg - diff if x in a and a[x][0] == 'l']:
            y = os.path.relpath(os.path.realpath(f'{D}/{x}'), os.path.realpath(D))
            chg = chg - {x} | {y} if y in diff else chg
    if twice:
        return k, 'wrong', a != b, c, f'counted twice: {sorted(twice)}'
    if k == 'zip' and re.search('password verification failed|password: \\s*$', ran.stdout) and 'it will ask' in out:  # it throws away what was typed too early, by chance
        return k, 'asked', a != look(), c, ''
    if bool(asked) != ('it will ask' in out or 'asks first' in out):
        return k, 'wrong', a != b, c, f'it {"asks" if asked else "does not ask"}, the preview says otherwise: {out.strip()!r}'
    if c.rstrip("'").endswith(' > after'):  # written only if the command ended the way the preview expects
        if ('after' in made) != ('after' in fresh) and 'only if the part before || fails' not in out:
            return k, 'wrong', a != b, c, f'the part at the end {"ran" if "after" in fresh else "did not run"}, the preview says otherwise: {out.strip()!r} {errors!r}'
        made.discard('after'), fresh.discard('after')
    for x, y in kept.items():
        if e.get(x, '')[:3] != a[y][:3]:
            return k, 'wrong', a != b, c, f'{x} should be what {y} was'
    if k in ('mv', 'cp', 'install', 'ln', 'redir', 'two', 'chain', 'in front') or came:
        for x, y in came.items():  # a file that moves stays as it was, and something new may take its old name
            if x not in chg and (x not in e or e[x] != a[y]):
                return k, 'wrong', a != b, c, f'{x} should be what {y} was'
            (made if x not in a else chg).add(x)
        new = made & set(a)
        if new - dele:
            return k, 'wrong', a != b, c, f'{sorted(new - dele)} is not new'
        dele -= set(e) & (made | set(came))
        made -= new
        diff -= new
        named = (made | new | chg) - set(came) if k == 'ln' else set()
        same = [x for x in chg - diff if x in e and (x in came or a[x][0] == 'd' or k == 'ln' and a[x] == e[x] and a[x][0] == 'l' or any(a[x][:2] == a[y][:2] for y in a if y != x))]
        chg -= {x for x in same if k != 'install' or a[x][0] != 'd'}  # it was replaced by something just like it
        lost = [x for x in e if (x in named or e[x] not in (a.get(x), a.get(came.get(x)))) and e[x][0] == 'l' and not os.path.exists(f'{D}/{x}')]
        if k == 'ln' and re.search(r' (-\w*s|--sym)', c.split(' -- ')[0]) and bool(lost) != ('leads nowhere' in out or 'to itself' in out):
            return k, 'wrong', a != b, c, f'these links lead nowhere: {lost}, the preview says otherwise'
    diff -= {x for x in diff - chg if x in first and any(first[x] == first.get(y) for y in (chg | dele if k == 'shred' else chg))}  # another name of a file that was named
    if k == 'git':
        good = (gone | fresh | diff) == chg | made | dele  # a > behind bash -c may make a file
    elif k in EXACT:
        good = not dele and made == fresh and (chg <= diff if '\nmore\n' in '\n' + out else chg == diff)
        for l in out.splitlines():  # also how each one changes
            z = l.split('\t')
            if good and z[0] == 'chg' and z[2] != 'the end of' and k in ('chmod', 'chown', 'chgrp', 'truncate'):
                o, n = a[norm(z[1])], e[norm(z[1])]
                if k == 'truncate':
                    good = z[2].startswith('permissions on' if n[5] == o[5] and o[2] != n[2] else 'the length' if n[5] > o[5] else 'cuts' if n[5] else 'empties')
                elif k == 'chmod':
                    good = z[2] == 'permissions on' and o[2] != n[2]
                else:
                    good = z[2] == {(0, 0): 'permissions on', (1, 0): 'the owner of', (0, 1): 'the group of', (1, 1): 'the owner and group of'}[o[3] != n[3], o[4] != n[4]]
        if k in ('chown', 'chgrp', 'truncate') and any(x in e and a[x][2] & ~e[x][2] & 0o6000 for x in chg) != ('will no longer run' in out):
            return k, 'wrong', a != b, c, 'the warning about the rights of its owner is missing, or there is no reason for it'
    elif k == 'silence' and ' >> ' in c:  # what ends with an error may add nothing to the file
        good = not dele and made == fresh and diff <= chg
    elif k in ('redir', 'dd', 'tee'):
        good = dele == gone and made == fresh and diff <= chg and all(x in a for x in chg)
    elif k in PACKERS and '\nmore\n' in '\n' + out and BEHIND.match(c):  # "at least", because root may look where you may not
        good = dele <= gone and made <= fresh and chg <= diff | written
    elif k in PACKERS:  # the new file may be the same as the old one, but then it was still written
        good = dele == gone and made == fresh and diff <= chg and chg <= diff | written
    elif k.startswith('tar'):  # what it unpacks may be the same as what was there, but then it was still written
        good = dele == gone and made == fresh and diff <= chg and chg <= diff | written
        folders = sum(a[x][0] == e[x][0] == 'd' and a[x][2:5] != e[x][2:5] for x in a if x in e) + (not same)
        said = re.search(r'sets new permissions (?:or owners )?on (\d+)', out)
        if good and not re.search('--recursive-unlink|--keep-newer', c) and folders != int(said[1] if said else 0):
            return k, 'wrong', a != b, c, f'the permissions of {folders} folders changed, the preview says otherwise: {out}'
    elif '\nmore\n' in '\n' + out and BEHIND.match(c) and len(dele) + len(made) + len(chg) < 5000:  # "at least"
        good = dele <= gone and made <= fresh and chg <= diff
    else:
        good = dele - made == gone and made - dele == fresh and chg == diff
    return (
        k,
        'right' if good else 'wrong',
        a != b,
        c,
        f'said: gone {sorted(dele)} new {sorted(made)} changed {sorted(chg)} | really: gone {sorted(gone)} new {sorted(fresh)} changed {sorted(diff)} {errors!r}',
    )


def in_time(job):  # a command that never ends must not stop the whole run without a word
    try:
        return one(job)
    except subprocess.TimeoutExpired:
        return job[0], 'wrong', False, job[1], 'this still ran after 5 minutes'


with concurrent.futures.ThreadPoolExecutor(min(8, (os.cpu_count() or 2) * 2)) as pool:
    jobs = [] if A.made_up else [*known(KNOWN, 'right'), *known(KNOWN_REMOVALS, 'right'), *known(KNOWN_STRAY, 'declined' if VERSION == '9.1' else 'right'), *known(KNOWN_MIXED, 'declined' if VERSION in ('9.3', '9.4') else 'right'), *known(KNOWN_LOCKED, 'right', 'notes.txt'), *known(KNOWN_DECLINED, 'declined'), *known(KNOWN_SHUT, 'declined', 'build'), *known(KNOWN_SHUT_COPY, 'right', 'build'), *known(KNOWN_SHUT_DOCS, 'declined', 'docs'), *known(KNOWN_KEPT_DOCS, 'right', 'docs'), *known(KNOWN_SETUID, 'right', 'a.log', 0o6755), *known(KNOWN_CLOSED, 'declined', 'src', 0), *known(KNOWN_EMPTY, 'right', '-dir/in', 0o700), *known(KNOWN_THEIRS, 'declined', 'docs', 0o700), *known(KNOWN_SETGID, 'declined', 'docs', 0o2755), *known(KNOWN_SEEN, 'declined', 'src', 0o055, True), *known(KNOWN_READ, 'right', 'a.log', 0o044, True), *known(KNOWN_OPEN, 'declined', 'docs', 0o777), *known(KNOWN_OPENED, 'right', 'src', 0)]
    if OURS and not A.made_up:
        jobs += [*known(KNOWN_BEHIND, 'right'), *known(KNOWN_BEHIND_DECLINED, 'declined'), *known(KNOWN_OTHERS, 'right', '.', 0o777), *known(KNOWN_OTHERS_DECLINED, 'declined', '.', 0o777), *known(KNOWN_UNSEEN, 'right', 'src', 0), *known(KNOWN_UNSEEN_DECLINED, 'declined', 'src', 0), *known(KNOWN_SHARED, 'right', 'b.log', 0o666), *known(KNOWN_SHARED_FOLDER, 'right', 'src', 0o777)]
    done = list(pool.map(in_time, jobs + [j for j in [prepare(t) for t in range(A.count)] if A.match in j[1]]))
    shown = list(pool.map(in_time, examples() if A.removals and not A.made_up and not A.root else []))
per = collections.defaultdict(collections.Counter)
for k, result, *_ in done:
    per[k][result] += 1
total = collections.Counter(r for _, r, *_ in done)
touched = [c for _, _, t, c, _ in done + shown if t]
print(', '.join(f"{k} {n['right']}/{n['right'] + n['wrong']}" for k, n in sorted(per.items())))
print(
    f"{A.image or 'this computer'}, seed {A.seed}{', in root' + chr(39) + 's shell' if A.root else ''}{', with removals' if A.removals else ''}{'' if GIT else ', without git'}: {total['right']} of {total['right'] + total['wrong']} previews exactly right, {total['declined']} declined, {len(touched)} touched a file"
)
if shown:
    n = collections.Counter(r for _, r, *_ in shown)
    print(f"{A.image}, examples in src/rules/: {len(shown) - n['wrong']} of {len(shown)} show what their file says, {n['right']} of them were run and did it")
for _, r, _, c, why in done if A.declined else []:
    if r == 'declined':
        print('  DECLINED', c, '|', why)
for c in (calls := fakes.called(TOP)):
    print('  THE PREVIEW RAN', c)
for c in touched:
    print('  PREVIEW CHANGED FILES:', c)
for _, r, _, c, why in [d for d in done + shown if d[1] == 'wrong'][: A.show]:
    print('  WRONG', c, '|', why)
print('scratch folders:', TOP)
sys.exit(bool(total['wrong'] or touched or calls or any(r == 'wrong' for _, r, *_ in shown)))
