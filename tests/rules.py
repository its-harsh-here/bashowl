"""Is what each file in src/rules/ says at its top true?

Asks for a preview of every example, which must show exactly the rows that stand under it. Then asks with every option the file lists:
the handled ones must get a preview, and the declined ones a "no preview" with a reason. Nothing is run but the line that makes the
sample folder. tests/truth.py --removals runs the examples for real, and tools/lists.py compares the kind with src/commands.txt.

    python3 tests/rules.py            every rule
    python3 tests/rules.py rm mv      only these
"""

import concurrent.futures, os, re, shutil, subprocess, sys, tempfile

import fakes

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RULES = ROOT + '/src/rules'
ASK = 'enable -f "$0/bashowl.so" bashowl && bashowl on "$0/engine.bash" || exit; for _line; do bashowl explain "$_line"; echo ==; done'


def names():
    return sorted(f[:-5] for f in os.listdir(RULES))


def read(name, rules=RULES):
    """The lines at the top, as a dict. A list goes on in lines that start with four more spaces."""
    top, key = {}, ''
    for l in open(f'{rules}/{name}.bash'):
        if not l.startswith('#'):
            break
        l = l[1:].rstrip('\n')
        m = re.match(r' ([^ :]+):(?: (.*))?$', l)
        if key != 'examples' and m:
            key = m[1]
            top[key] = [] if key == 'examples' else m[2] or ''
        elif key == 'examples':
            top[key].append(l[3:])
        elif key:
            top[key] += ' ' + l.strip()
    return top


def examples(top):
    """Pairs: a command, and the rows it shows."""
    pairs = []
    for l in top['examples']:
        if l.startswith('$ '):
            pairs.append((l[2:], []))
        elif pairs:
            pairs[-1][1].append(l)
        else:
            sys.exit(f'The examples must start with a line like "#   $ rm a.log", not with: {l}')
    return pairs


def same(wanted, shown):
    """Are these the same rows? Only the order of the names in a row may differ: for what is in a folder, it is the disk's."""
    order = lambda rows: [sorted(re.split(': |  ', row)) for row in rows]
    return order(wanted) == order(shown)


def check(name, src):
    top, bad = read(name, src + '/rules'), []
    bad += [f'the line "{k}:" is missing' for k in (name, 'kind', 'options', 'declined', 'folder', 'examples') if not top.get(k)]
    if bad:
        return 0, 0, bad
    bad += [f'{w} asks only about the person at the keyboard. Behind sudo -u NAME somebody else runs the command: use _owl_may, _owl_owns or me' for w in re.findall(r'(?m)^[^#\n]*?(-[wO] (?=["$])|\$EUID|\(\( ?!? ?EUID)', open(f'{src}/rules/{name}.bash').read()) if name != 'sudo']
    shows = examples(top)
    first = shows[0][0]

    def line(option):  # the first example, with this option in it
        if name == 'git':
            return f'git {option}'
        return f'{first} {option}' if name in ('find', 'tee') else first.replace(name, f'{name} {option}', 1)

    options = [(o, good) for key, good in (('options', True), ('declined', False)) for o in top[key].split(', ') if o != 'none']
    lines = [c for c, _ in shows] + [line(o) for o, _ in options]
    folder = tempfile.mkdtemp(prefix='bashowl-rule-')
    env = dict(PATH=src + '/fakes:' + os.environ['PATH'], LANG='C.UTF-8', HOME='/home/you', SHELL='/bin/bash')
    subprocess.run(['bash', '-ec', top['folder']], cwd=folder, env=env, check=True)
    run = subprocess.run(['bash', '--norc', '-c', ASK, src, *lines], cwd=folder, env=env, capture_output=True, text=True)
    subprocess.run(['chmod', '-R', 'u+rwx', folder])  # an example may need a folder that is closed
    shutil.rmtree(folder)
    rows = run.stdout.split('==\n')[:-1]
    if len(rows) != len(lines):
        return 0, 0, bad + ['the previews stopped early: ' + run.stderr]
    for (c, wanted), r in zip(shows, rows):
        if not same(wanted, r.splitlines()):
            bad.append('\n    '.join([f'the example "{c}" should show', *(wanted or ['nothing']), 'but shows', *(r.splitlines() or ['nothing'])]))
    for (o, good), r in zip(options, rows[len(shows) :]):
        if good == ('no preview: ' in r) or 'went wrong' in r or 'as an option' in r:
            bad.append(f'{o} is listed as {"handled" if good else "declined"}, but "{line(o)}" says: {r.strip() or "nothing"}')
    return len(shows), len(options), bad


if __name__ == '__main__':
    asked = sys.argv[1:] or names()
    with tempfile.TemporaryDirectory(prefix='bashowl-') as src:
        for f in ('src/bashowl.so', 'src/engine.bash', 'src/commands.txt'):
            shutil.copy(f'{ROOT}/{f}', src)
        shutil.copytree(RULES, src + '/rules')
        fakes.make(src)
        if not os.getuid():  # root never meets a permission problem, so go on as "nobody", as tests/truth.py does
            subprocess.run(['chown', '-R', '65534:65534', src], check=True)
            os.chdir(src)
            os.setgroups([])
            os.setgid(65534)
            os.setuid(65534)
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            done = dict(zip(asked, pool.map(lambda n: check(n, src), asked)))
        called = fakes.called(src)
    wrong = [f'  WRONG {n}: {b}' for n, (*_, bad) in done.items() for b in bad] + [f'  WRONG: a preview really called {c}' for c in called]
    shown, tried = (sum(d[i] for d in done.values()) for i in (0, 1))
    print(f'{len(asked)} rules with {shown} examples and {tried} options, {len(wrong)} not as their file says', *wrong, sep='\n')
    sys.exit(bool(wrong))
