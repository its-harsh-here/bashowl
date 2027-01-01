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

import argparse, atexit, collections, concurrent.futures, hashlib, inspect, json, os, random, re, shutil, stat, subprocess, sys, tempfile
import images, rules

ap = argparse.ArgumentParser(formatter_class=argparse.RawDescriptionHelpFormatter, description=__doc__)
ap.add_argument('count', type=int)
ap.add_argument('--seed', type=int, default=random.randrange(10**6))
ap.add_argument('--image', default='')
ap.add_argument('--removals', action='store_true')
ap.add_argument('--only', default='', help='only these commands, as in chmod,chown')
ap.add_argument('--made-up', action='store_true', help='only random commands, without the fixed list of old mistakes')
ap.add_argument('--show', type=int, default=12, help='how many misses to print')
A = ap.parse_args()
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
if A.image:
    tool = (
        shutil.which('docker' if ROOT else 'podman')
        or shutil.which('docker')
        or sys.exit('This needs podman or docker. On Debian, as an ordinary user: sudo apt install podman')
    )
    name = os.path.basename(TOP).lower().replace('_', '-')
    PLUGIN = '/opt/bashowl'
    images.build(tool, A.image)
    keep = ['--userns=keep-id'] if tool.endswith('podman') else []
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
            '--user',
            f'{USER}:{GROUP}',
            '--group-add',  # a second group, which chgrp may give files to
            '100',
            *keep,
            '-v',
            f'{TOP}:{TOP}:z',
            '-v',
            f'{SRC}:{PLUGIN}:ro,z',
            A.image,
            'sleep',
            'infinity',
        ],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    atexit.register(subprocess.run, [tool, 'kill', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    INSIDE = [tool, 'exec', name]
    if OURS and subprocess.run([*INSIDE, 'sudo', 'true'], stdin=subprocess.DEVNULL).returncode:
        sys.exit(f'An ordinary user cannot use sudo in {A.image}.')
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
if OURS and not GIT:
    sys.exit('This needs git, on this computer and in the image.')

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
    run = subprocess.run([*INSIDE, 'sudo', 'python3', '-c', code, d], capture_output=True, text=True, errors='surrogateescape', check=True)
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


FREE = ' # clean.requireForce=false'  # one() then sets this in the scratch repository


def cmd():
    k, c = one_cmd()
    if k in EXACT and OURS and R.random() < 0.2 and not c.startswith('TMPDIR'):  # root may do more, and sees more
        c = 'sudo ' + c
    if k in ('mv', 'cp', 'sed', 'tar', 'dd', 'rm', 'find', *EXACT) and R.random() < 0.25:  # does it end with an error?
        c += R.choice([' && ', ' || ']) + 'echo hi > after'
    return k, c


# These say exactly what changes: a file that already has the mode or the owner isn't named. They are also tried with sudo and as root.
MODES = ['600', '600', '644', 'a-x', '755', 'a+x', 'g-w', '777', '-x', 'go=', '700', '0644', 'u=rwX,go=', 'u-x', 'a-r', '+w', 'g=u', '000', 'u+s']
MODES += ['-w', '+x', '=755', 'u=g', 'o=u-w', 'g+s', '1777', '2755', '00755', 'a=,u+rw', '-r', '+X', 'u+x,g=u,o-rwx', '+t', 'ug=rw', 'u+rwx', '8', 'u+z', 'a-st']
EXACT = ('chmod', 'chown', 'chgrp', 'touch', 'mkdir', 'mktemp', 'mkfifo', 'mknod', 'truncate')


def one_cmd():
    k = R.choice(
        A.only.split(',') if A.only else
        ['mv'] * 3
        + ['cp'] * 3
        + ['sed'] * 3
        + ['chmod', 'chmod', 'chown', 'chown', 'chgrp', 'touch', 'touch', 'mkdir', 'mkdir', 'mktemp', 'mkfifo', 'mknod', 'truncate', 'truncate', 'tar', 'redir', 'redir', 'chain', 'two', 'two', 'dd', 'tee']
        + (['git'] * 2 if GIT else [])
        + (['rm'] * 5 + ['find'] * 3 + (['clean'] if GIT else []) if A.removals else [])
    )
    if k == 'mv':
        often = ['-f', '-n', '-v', '-i', '--force', '--no-clobber', '--interactive', '--verbose']
        to = R.choice([fl, dr, dr, dr] + new('new', 'new.txt', 'src/new.c', '$dir', 'nodir/x', 'new/', 'other', 'link', '.', 'link.txt'))()
        return k, 'mv ' + mix(options(often, ['-u', '-b', '-t docs', '-T', '--backup=numbered', '-S .x']), names([1, 1, 1, 2]) + [to])
    if k == 'cp':
        often = ['-r', '-r', '-R', '-a', '-n', '-f', '-p', '-v', '-i', '-d', '--recursive', '--archive', '--no-clobber', '--force', '--preserve=mode']
        to = R.choice([fl, dr, dr, dr] + new('new', 'new.txt', '$size', 'new/', 'other', 'link', '.', 'link.txt'))()
        rare = ['-u', '-b', '-t docs', '-T', '--parents', '-l', '-s', '-L', '-P', '-H', '-x']
        return k, 'cp ' + mix(options(often, rare), names([1, 1, 1, 2]) + [to])
    if k == 'sed':
        scripts = ['s/foo/bar/', 's/=/: /g', '2d', '/host/d', "'s/[0-9]+/N/'", 's/zzz/y/', "'$d'", "'s/a$/b/;s/`x`/y/'", '"s/host/$p/"', '1!d', '5q', "'s/o/0/gp'"]
        more = options(['-n', '-E', '-r', '-s', '-u', '--quiet', '--regexp-extended'], ['-z', '-l 5', '--posix', '--debug', '--follow-symlinks'])
        inplace = R.choice(['-i', '-i', '-i', '-i.bak', '-in', '-Ei', '-ni', '--in-place', '--in-place=.old', '-i.log'])
        opts = [inplace] + more
        R.shuffle(opts)
        files = R.choice(
            [lambda: names([1, 1, 2])] * 4
            + [lambda: [fl()], lambda: [fl(), fl()], lambda: ['a.log', 'a.log.bak']]
            + new(['*.txt'], ['*.log'], ['src/*.c'], ['$n', '$t'])
        )()
        if R.random() < 0.12:
            p = R.choice(['a.log', 'b.log', 'notes.txt', 'src/main.c'])
            files = [spell(p), spell(p)]
        if R.random() < 0.3:
            opts += ['-e ' + R.choice(scripts) for _ in range(R.choice([1, 2]))]
            return k, 'sed ' + mix(opts, files)
        return k, 'sed ' + mix(opts, [R.choice(scripts)] + files)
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
        f, z = R.choice([('t.tar', ''), ('t.tar', ''), ('t.tgz', 'z')])
        if R.random() < 0.6:  # as separate words, in any order
            l = ['-x', R.choice(['-f ' + f, '-f' + f, '--file=' + f, '--file ' + f])]
            l += options(['-v', '-p', '-C build', '-C docs', '-C src/', '-Csrc', '--directory=docs', '-C empty', '-C link', '--verbose'], ['-k', '-O', '--strip-components=1', '-m', 'notes.txt', '-t'])
            l += ['-z'] if z and R.random() < 0.5 else []
            R.shuffle(l)
            return k, 'tar ' + ' '.join(l)
        return k, 'tar ' + R.choice(
            [f'xf {f}', f'-xvf {f}', f'xvf {f} -C docs', f'-x{z}f {f}', f'x{z}vf {f} -C src', f'-C src -xf {f}', f'xf {f} notes.txt', f'-xf{f}', f'tf {f}', f'xkf {f}', f'xfC {f} build', f'xCf build {f}']
        )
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
        roots = R.choice([['.'], ['src'], ['build'], ['src', 'docs'], ['./build'], ['$args'], [], ['link'], ['link/'], ['./'], ['other'], ['nofile', 'src'], related()])
        tests = ["-name '*.log'", "-name '*.txt'", '-type f', '-type f', '-type d', '-type l', '-empty', '-size +200c', "-name '*.[ch]'", "-name 't*'", '-iname SRC']
        tests += ["-path '*/inc*'", '-name inc', '-writable', '-perm -u+w', '-newer a.log', '-mtime -1', '-samefile b.log', '-print', '-print0', "-printf '%p\\n'", '-links 1', '-true']
        l = []
        for _ in range(R.choice([0, 1, 1, 2, 2, 3])):
            t = R.choice(['', '', '', '! ', '-not ']) + R.choice(tests)
            if R.random() < 0.15:
                t = f'\\( {t} -o {R.choice(tests)} \\)'
            l.append(t)
        l.insert(R.choice([len(l), len(l), R.randint(0, len(l))]), '-delete')
        if R.random() < 0.05:
            l.insert(R.randint(0, len(l)), R.choice(['-prune', '-quit', '-delete']))
        for i in range(len(l) - 1, 0, -1):
            if R.random() < 0.15:
                l.insert(i, R.choice(['-o', '-o', '-a', ',']))
        for o in options(['-maxdepth 1', '-mindepth 1', '-maxdepth 2', '-depth'], ['-xdev', '-daystart', '-noleaf']) if R.random() < 0.3 else []:
            l.insert(R.choice([0, 0, R.randint(0, len(l))]), o)
        return k, ' '.join(['find', *roots, *l])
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
    return k, 'rm ' + mix(options(often, ['--one-file-system', '--verbose', '--preserve-root', '--interactive', '-x', '--rec']), names([1, 1, 1, 2, 3]))


# Mistakes we made once, and commands close to them. Every run tries these too, in a folder where all the files are there.
KNOWN = {
    'mv': [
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
        'tar -C docs -xf t.tar -C img',
        'tar -C docs -xf t.tar -C docs',
        'tar --directory=other --file=t.tar -C docs --extract',
    ],
    'git': [
        'git reset --hard -- HEAD',
        'git reset --hard -q HEAD --',
        'git checkout -- link src',
        'git checkout -- src nofile',
        'git restore src docs/notes.txt docs',
    ],
    'redir': [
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
    'no words with rm': ['rm && cp a.log new.txt', 'rm || cp a.log new.txt'],
    'find': [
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
    'sed': [
        'sed -i 1d a.log a.log',
        'sed -i 1d a.log ./a.log',
        'sed -i 1d src/main.c link/main.c',
        'sed -i.bak 1d a.log a.log.bak',
        'sed -i.log 1d x x.log',
        'sed -i.bak 1d a.log.bak a.log',
        'sed -i 2q a.log b.log',
        "sed -i -e 1d -e '/x/Iq' a.log b.log",
    ],
    'mv': [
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
        'cp -rL link src',
        'cp -r docs other/docs build',
        'cp -r docs other/docs/new.txt other',
        'cp -a link.txt chain',
        'cp -d chain link.txt',
        'cp -r link other',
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
        "find . -name '*.log' -delete -quit",
        'find empty -empty -delete',
        'find empty -empty -delete -type f',
        'find src ! -empty -delete',
        'find src -xtype f -delete',
        'find src src/inc -maxdepth 1 -delete',
        'find -L src -delete',
        'find . -writable -delete',
        "find . -name '*.log' -delete -true -false -o -type f",
        'find src -type f -delete -ls',
        'find src -type f -delete -size +1k && cp a.log new.txt',
        "find . -name '*.log' -delete > found.log",
    ],
    'redir': [
        'echo hi >> b.log > b.log',
        'cp a.log new >> ./a.log',
    ],
    'tar': [
        'tar -tf t.tar -x',
        'tar xf t.tar > a.log',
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
}
KNOWN_SHUT = {  # And these in a folder where build is read-only
    'mv': ['mv build/tmp// docs', 'mv build/tmp// build/tmp .'],
    'sed': ['sed -i s/zzz/y/ build/a.log || cp a.log new.txt'],
}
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
    'tee': ['echo hi | tee src/main.c a.log'],
}
KNOWN_OPENED = {  # But this opens it, and this is refused
    'chmod': ['chmod -R 700 src', 'chmod -R g=u src || cp a.log new.txt'],
    'chown': [f'chown -R {USER} src || cp a.log new.txt'],
}


ME = dict(
    LANG='C.UTF-8',
    HOME='/tmp',
    GIT_AUTHOR_NAME='t',
    GIT_AUTHOR_EMAIL='t@t',
    GIT_COMMITTER_NAME='t',
    GIT_COMMITTER_EMAIL='t@t',
    GIT_CONFIG_GLOBAL='/dev/null',
    **V,
)


def examples():  # the ones in the rules. What is outside their folder, or needs sudo, is asked for but not run
    for name, top in TOPS.items():
        for c, rows in rules.examples(top) if GIT or name != 'git' else []:
            D = f'{TOP}/example-{len(os.listdir(TOP))}'
            os.makedirs(D)
            run = top['kind'] == '1' and not re.search(r'''sudo|~|\$\w|\.\.|(^|[\s='"<>])/(?!dev/null)''', c) and not any(' /tmp/' in r for r in rows)
            yield 'clean' if c.startswith('git clean') else name, c, D, [], [], (top['folder'], rows, run)


def sh(d, script, *a, answer='', root=False, env={}):  # the "|| exit" matters: never run a command anywhere but in its scratch folder
    c = ['bash', '--norc', '-c', 'cd -- "$1" || exit\nshift\n' + script + '\nwait', 'x', d, *a]
    if INSIDE:
        return subprocess.run(
            [*INSIDE[:2], '-i', *[x for k, v in (ME | env).items() for x in ('-e', f'{k}={v}')], *INSIDE[2:], *(['sudo', '-E'] if root else []), *c],
            capture_output=True,
            text=True,
            errors='surrogateescape',
            input=answer,
        )
    return subprocess.run(
        c,
        env=dict(PATH=os.environ['PATH'], **ME | env),
        capture_output=True,
        text=True,
        errors='surrogateescape',
        input=answer,
    )


def prepare(turn):  # everything random happens here, in order, so that a seed gives the same run again
    k, c = cmd()
    D = f'{TOP}/{turn}'
    tree(D)
    edits = [R.random() < 0.6 for _ in range(2)]
    if k == 'tar':
        held = LOCKED[:]
        tree(D + '-packed')
        LOCKED[:] = held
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
    return k, c, D, edits, locked, ''


def known(lines, wanted, shut='', mode=0o555):
    for k, c in [(k, c) for k in lines for c in lines[k] if (A.removals or k not in KNOWN_REMOVALS) and (GIT or k != 'git')]:
        D = f'{TOP}/known-{len(os.listdir(TOP))}'
        tree(D, full=True)
        if k == 'tar':
            tree(D + '-packed', full=True)
        yield k, c, D, [] if k in EXACT else [True, True], [(f'{D}/{shut}', mode)] if shut else [], wanted


def one(job):
    k, c, D, edits, locked, wanted = job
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
    if k == 'tar' and not example:
        subprocess.run(
            'tar cf t.tar src docs notes.txt a.log 2>/dev/null; tar czf t.tgz src docs notes.txt 2>/dev/null',
            shell=True,
            cwd=D + '-packed',
        )
        for a in ('t.tar', 't.tgz'):
            shutil.move(f'{D}-packed/{a}', f'{D}/{a}')
    for p, m in locked:
        os.chmod(p, m)
    root = k in EXACT and ('root', '', '') in edits
    for p, who, m in edits if k in EXACT else []:
        if who:
            subprocess.run([*INSIDE, 'sudo', 'sh', '-c', 'chown "$1" "$2"; [ ! "$3" ] || chmod "$3" "$2"', 'x', who, p, m], check=True)
    env = dict(HOME='/home/you') if example else dict(TMPDIR='./docs') if k == 'mktemp' else {}
    look = root_snap if k in EXACT and OURS and not example and (root or edits or 'sudo ' in c) else snap
    a = look(D)
    bare = f'unset {" ".join(V)}\n' if example else ''  # an example knows no names but those that are always there
    on = f'{bare}enable -f {PLUGIN}/bashowl.so bashowl && bashowl on {PLUGIN}/engine.bash && '
    out = sh(D, on + 'BASHOWL_RAW=1 && bashowl explain "$1"', c, root=root, env=env).stdout
    if example:
        shown = sh(D, on + 'bashowl explain "$1"', c, env=env).stdout.splitlines()
        if not rules.same(rows, shown):
            return k, 'wrong', a != snap(D), c, f'the example should show {rows}, but shows {shown}'
        if not real:
            return k, 'asked', a != snap(D), c, ''
    b = look(D)
    if 'something went wrong' in out:
        return k, 'wrong', a != b, c, 'the preview broke: ' + out.strip().replace('\n', ' | ')
    base = re.match(r'(?:(?:builtin|command) )?cd (\S+)', c)
    base = base[1] if base and os.path.isdir(f'{D}/{base[1]}') else ''

    def norm(x):  # one name for each file, also when the path goes through a link to a folder
        if x.endswith('/.') or k in EXACT and x.endswith('/'):  # link/. is the folder itself
            return os.path.relpath(os.path.realpath(os.path.join(D, base, x)), os.path.realpath(D))
        d, n = os.path.split(os.path.normpath(os.path.join(D, base, x)))
        return os.path.relpath(os.path.join(os.path.realpath(d), n), os.path.realpath(D))

    names = [norm(l.split('\t')[1]) for l in out.splitlines() if l.split('\t')[0] in ('del', 'over', 'chg')]
    twice = {x for x in names if names.count(x) > 1}
    dele, made, chg, refuse = set(), set(), set(), not out and k == 'nothing'
    for l in out.splitlines():
        z = l.split('\t')
        if z[0] == 'del':
            dele.add(norm(z[1]))
        elif z[0] == 'make':
            made.add(norm(z[1]))
        elif z[0] in ('over', 'chg'):
            chg.add(norm(z[1]))
        elif z[0] == 'move':
            s_, t_ = norm(z[1]), norm(z[2])
            for x in [x for x in a if x == s_ or x.startswith(s_ + '/')]:
                dele.add(x)
                n = t_ + x[len(s_) :]
                (chg if n in a and n not in dele else made).add(n)
        elif z[0] == 'why' or l.startswith('no preview'):
            refuse = True
    # without running it: cp -rL link src, for one, makes folders inside each other until the name is too long to read back
    if refuse and wanted != 'right':
        return k, 'declined', a != b, c, ''
    if refuse or wanted == 'declined':
        return k, 'wrong', a != b, c, f'this should {"not " if refuse else ""}be declined: ' + out.strip()
    first = {x: os.lstat(f'{D}/{x}').st_ino for x in a if os.path.lexists(f'{D}/{x}')}
    times = lambda set_: [tuple(x) for x in json.loads(
        subprocess.run([*INSIDE[:2], '-i', *INSIDE[2:], 'sudo', '-E'][: 99 if look is root_snap else 0] + ['python3', '-c', TIMES, D, set_], input='\0'.join(a), capture_output=True, text=True, errors='surrogateescape', check=True).stdout)]
    was = dict(zip(a, times('1'))) if k == 'touch' else {}
    asked = re.search('(rm: (remove|descend into)|(mv|cp): (overwrite|replace|unwritable)) ', sh(D, bare + c, answer='y\n' * 99, root=root, env=env).stderr)
    then = dict(zip(a, times(''))) if k == 'touch' else {}
    e = look(D)
    gone = {x for x in a if x not in e}
    fresh = {x for x in e if x not in a}
    diff = {x for x in e if x in a and a[x] != e[x] and not (a[x][0] == e[x][0] == 'd' and k not in EXACT)}
    if k == 'touch':  # a folder's time also changes when something new is in it
        diff = {x for x in a if was[x] != then[x] and (x in chg or not any(os.path.dirname(y) == x for y in fresh))}
        diff -= {x for x in diff - chg if a[x][0] in 'ld' and was[x][1] == then[x][1]}  # and a wildcard or a link that is followed counts as reading
    for x in [x for x in made if 'XXX' in x]:  # mktemp makes up the letters
        like = re.escape(x[: x.rindex('XXX')].rstrip('X')) + '[0-9A-Za-z]' * (len(x[: x.rindex('XXX') + 3]) - len(x[: x.rindex('XXX')].rstrip('X'))) + re.escape(x[x.rindex('XXX') + 3 :])
        made = made - {x} | {y for y in fresh if re.fullmatch(like, y)}
    if twice:
        return k, 'wrong', a != b, c, f'counted twice: {sorted(twice)}'
    if bool(asked) != ('it will ask' in out):
        return k, 'wrong', a != b, c, f'it {"asks" if asked else "does not ask"}, the preview says otherwise'
    if c.endswith(' > after'):  # written only if the command ended the way the preview expects
        if ('after' in made) != ('after' in fresh) and 'only if the part before || fails' not in out:
            return k, 'wrong', a != b, c, f'the part at the end {"ran" if "after" in fresh else "did not run"}, the preview says otherwise'
        made.discard('after'), fresh.discard('after')
    diff -= {x for x in diff - chg if x in first and any(first[x] == first.get(y) for y in chg)}  # another name of a file that was named
    if k == 'git':
        good = (gone | fresh | diff) == chg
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
    elif k in ('redir', 'dd', 'tee'):
        good = dele == gone and made == fresh and diff <= chg and all(x in a for x in chg)
    else:
        good = dele - made == gone and made - dele == fresh and chg == diff
    return (
        k,
        'right' if good else 'wrong',
        a != b,
        c,
        f'said: gone {sorted(dele)} new {sorted(made)} changed {sorted(chg)} | really: gone {sorted(gone)} new {sorted(fresh)} changed {sorted(diff)}',
    )


with concurrent.futures.ThreadPoolExecutor(min(8, (os.cpu_count() or 2) * 2)) as pool:
    jobs = [] if A.made_up else [*known(KNOWN, 'right'), *known(KNOWN_REMOVALS, 'right'), *known(KNOWN_LOCKED, 'right', 'notes.txt'), *known(KNOWN_DECLINED, 'declined'), *known(KNOWN_SHUT, 'declined', 'build'), *known(KNOWN_SETUID, 'right', 'a.log', 0o6755), *known(KNOWN_CLOSED, 'declined', 'src', 0), *known(KNOWN_OPENED, 'right', 'src', 0)]
    done = list(pool.map(one, jobs + [prepare(t) for t in range(A.count)]))
    shown = list(pool.map(one, examples() if A.removals and not A.made_up else []))
per = collections.defaultdict(collections.Counter)
for k, result, *_ in done:
    per[k][result] += 1
total = collections.Counter(r for _, r, *_ in done)
touched = [c for _, _, t, c, _ in done + shown if t]
print(', '.join(f"{k} {n['right']}/{n['right'] + n['wrong']}" for k, n in sorted(per.items())))
print(
    f"{A.image or 'this computer'}, seed {A.seed}{', with removals' if A.removals else ''}{'' if GIT else ', without git'}: {total['right']} of {total['right'] + total['wrong']} previews exactly right, {total['declined']} declined, {len(touched)} touched a file"
)
if shown:
    n = collections.Counter(r for _, r, *_ in shown)
    print(f"{A.image}, examples in src/rules/: {len(shown) - n['wrong']} of {len(shown)} show what their file says, {n['right']} of them were run and did it")
for c in touched:
    print('  PREVIEW CHANGED FILES:', c)
for _, r, _, c, why in [d for d in done + shown if d[1] == 'wrong'][: A.show]:
    print('  WRONG', c, '|', why)
print('scratch folders:', TOP)
sys.exit(bool(total['wrong'] or touched or any(r == 'wrong' for _, r, *_ in shown)))
