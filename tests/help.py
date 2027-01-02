"""Do "bashowl help" and the manual page name every setting and command that exists, and none that doesn't?

python3 tests/help.py    (also part of make check)

It installs bashowl into a scratch folder, because "make install" finishes the manual page.
"""

import glob, os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# These exist, but aren't for people: the engine asks the plugin with "expand", "forget", "kind", "may", "runs" and "split", and the tests read BASHOWL_RAW.
INTERNAL = {'expand', 'forget', 'holds', 'kind', 'may', 'runs', 'split', 'BASHOWL_RAW'}
res = []


def check(name, good, more=''):
    res.append(good)
    if not good:
        print('  FAILED', name, more)


def run(*cmd, **k):
    return subprocess.run(cmd, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **k)


def bash(script, **env):
    load = f'enable -f {lib}/bashowl.so bashowl && bashowl on {share}/engine.bash || exit 9; '
    return run('bash', '--norc', '-c', load + script, cwd=tmp, env={**os.environ, **env})


# Ubuntu's small images have a man that only says it was removed
man = shutil.which('man') and 'minimized' not in run('man', 'man').stdout
tmp = tempfile.mkdtemp(prefix='bashowl-help-')
try:
    # PREFIX on the command line of an outer make would win over ours
    clean = {k: v for k, v in os.environ.items() if k not in ('MAKEFLAGS', 'MAKEOVERRIDES', 'MFLAGS', 'DESTDIR')}
    made = run('make', '-C', ROOT, 'install', f'PREFIX={tmp}', 'DESTDIR=', env=clean)
    if made.returncode:
        sys.exit(made.stdout)
    lib, share, page = tmp + '/lib/bashowl', tmp + '/share/bashowl', tmp + '/share/man/man1/bashowl.1'

    source = ''.join(open(f).read() for f in glob.glob(ROOT + '/src/*.*') + glob.glob(ROOT + '/src/rules/*') if re.search(r'\.(c|bash|sh)$', f))
    words = set(re.findall(r'strcmp\(verb, "(\w+)"', source)) - INTERNAL
    settings = set(re.findall(r'\bBASHOWL_[A-Z_]+\b', source)) - INTERNAL
    previews = {os.path.basename(f)[:-5] for f in glob.glob(ROOT + '/src/rules/*.bash')}
    check('the source is read correctly', {'on', 'off', 'explain'} <= words and settings and {'rm', 'mv'} <= previews)

    needs = max(int(v) for v in re.findall(rb'GLIBC_2\.(\d+)', open(ROOT + '/src/bashowl.so', 'rb').read()))
    check('the plugin also loads on Ubuntu 22.04, which has version 2.35 of the C library', needs <= 35, f'it needs 2.{needs}')
    shown = bash('bashowl help')
    check('bashowl help ends well', shown.returncode == 0, shown.stdout)
    manual = re.sub(r'(?m)^\.\\".*\n|\\f.|\\&', '', open(page).read()).replace(r'\-', '-').replace(r'\(aq', "'")
    check('the manual page is filled in', '@' not in re.sub(r'(?m)^\.\\".*', '', manual))
    texts = {'bashowl help': shown.stdout, 'the manual page': manual}

    if man:
        seen = run('man', '-M', tmp + '/share/man', 'bashowl', env={**os.environ, 'MANWIDTH': '80', 'MANPAGER': 'cat', 'LC_ALL': 'C.UTF-8', 'MAN_KEEP_FORMATTING': ''})
        check('man bashowl works', seen.returncode == 0 and 'SETTINGS' in seen.stdout, seen.stdout)
        texts['man bashowl'] = seen.stdout
        odd = run('sh', '-c', 'man --warnings -E UTF-8 -l -Tutf8 -Z "$1" 2>&1 >/dev/null', 'sh', page).stdout     # as lintian does
        check('the manual page has no formatting mistakes', not odd, odd)
        for width in range(40, 121, 8):  # no name may be broken at the end of a line, wherever that is
            narrow = run('man', '-M', tmp + '/share/man', 'bashowl', env={**os.environ, 'MANWIDTH': str(width), 'MANPAGER': 'cat', 'LC_ALL': 'C.UTF-8', 'MAN_KEEP_FORMATTING': ''}).stdout
            broken = [n for n in sorted(previews) if not re.search(rf'(?<!\S){re.escape(n)}(,|\n)', narrow)]
            check(f'man bashowl, {width} wide, breaks no name', not broken, str(broken))
    for where, text in texts.items():
        for w in sorted(words):
            check(f'{where} names bashowl {w}', re.search(rf'\bbashowl {w}\b', text) is not None)
        for s in sorted(settings):
            check(f'{where} names {s}', re.search(rf'\b{s}\b', text) is not None)
        check(f'{where} names no setting that is gone', set(re.findall(r'\bBASHOWL_[A-Z_]+\b', text)) <= settings)
        begin = text.rfind('these commands:')
        listed = re.findall(r'[\w.+-]+', text[begin + 15 :].split('Not every option')[0].replace('.RS 4', '').replace('.RE', '').replace('.PP', '').replace('.nh', '').replace('.hy', ''))
        check(f'{where} lists exactly the commands with a preview', sorted(listed) == sorted(previews), str(sorted(set(listed) ^ previews)))
    for w in re.findall(r'(?m)^  bashowl (\w+)', shown.stdout) + re.findall(r'(?m)^\.BI? "?bashowl (\w+)', manual):
        check(f'bashowl {w} exists', w in words)

    for f in re.findall(r'(?m)^\.I (/\S+)', manual):
        check(f'{f} is where the manual page says', os.path.exists(f))
    check('bashowl --help and -h', bash('bashowl --help').stdout == bash('bashowl -h').stdout == shown.stdout)
    check("bash's own help", 'bashowl explain' in bash('help bashowl').stdout)
    check('an unknown word is an error', bash('bashowl nonsense').returncode == 2)
    check('explain without quotes is an error, not silence', bash('bashowl explain rm a b').returncode == 2)
    off = run('sh', tmp + '/bin/bashowl', 'help').stdout
    check('help before it is switched on', off.startswith(shown.stdout) and 'not switched on' in off, off)

    # What the two texts say about BASHOWL_LIMIT
    os.mkdir(tmp + '/files')
    for n in 'abc':
        open(f'{tmp}/files/{n}', 'w').close()
    for limit, want in {'2': 'at least 2 files', '3': 'deletes 3 files', '0': 'deletes 3 files', 'abc': 'deletes 3 files', '08': 'deletes 3 files', '': 'deletes 3 files', 'x[$(touch ran)]': 'deletes 3 files'}.items():
        got = bash("cd files; bashowl explain 'rm *'", BASHOWL_LIMIT=limit).stdout
        check(f'BASHOWL_LIMIT={limit}', want in got, got)
    check('BASHOWL_LIMIT never runs code', not os.path.exists(tmp + '/files/ran'))
finally:
    shutil.rmtree(tmp)
print(f'help and manual page: {sum(res)} of {len(res)} checks pass' + ('' if man else ' (man is not installed here, so the page was only read as text)'))
sys.exit(not all(res))
