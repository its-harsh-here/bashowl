"""Asks for previews in a folder with 100,000 files, as in "rm d/*". Nothing is run, so this is safe on any computer.

    python3 tests/many.py

The goal is 300 ms. The test fails only after 3 times that, because the computers that run it for every change are slower and busy.
"""

import os, re, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANY = 'no preview: more than 1500 names are too many to check '
ONLY = 'these are more than 1500 names, and only the first ones were looked at'
ASK = f'enable -f {ROOT}/src/bashowl.so bashowl && bashowl on {ROOT}/src/engine.bash && bashowl explain "$1"'
# the command, and what must be among the rows
CASES = [
    ('rm d/*', ['deletes at least 500 files: ', ONLY]),
    ('rm d/* -rf', ['deletes at least 500 files: ', ONLY]),  # the option after all the names counts
    ('rm -rf d/* /', ['this is your entire system', ONLY]),  # and so does the folder that matters most
    ('rm -rf d/* /etc', ['includes top-level system folders: /etc']),
    ('rm -rf d/* ~', ['this is your whole home folder']),
    ('rm d/* d/.', ['rm refuses to delete d/.']),
    ('rm d/* && mv a b', ['no preview: the part before && may end with an error']),  # one of the rest may be a folder
    ('rm -d d/*', [MANY + 'with -d']),
    ('rm -rf d', ['deletes at least 4999 files and 1 folder: ']),
    ('mv d/* e', [MANY + 'one by one']),
    ('cp d/* e', [MANY + 'one by one']),
    ('ln -s d/* e', [MANY + 'one by one']),
    ('gzip d/*', [MANY + 'one by one']),
    ('zstd d/*', [MANY + 'one by one']),
    ('gzip -r d', ['deletes at least ', 'creates at least ']),
    ('zip new d/*', [MANY + 'one by one']),
    ('zip -r new d', ['']),  # creates new.zip, or on a slow computer no preview
    ('unzip d.zip', ['overwrites at least 999 files: ']),
    ('mv d e', ['moves d to e/d']),
    ('mv d/f1 e', ['moves d/f1 to e/f1']),
    ('cp -r d e', ['creates at least 4999 files and 1 folder: ']),
]

with tempfile.TemporaryDirectory(prefix='bashowl-many-') as top:
    for d in ('d', 'e', 'home'):
        os.mkdir(f'{top}/{d}')
    open(top + '/a', 'w').close()
    for i in range(100_000):
        os.close(os.open(f'{top}/d/f{i}', os.O_CREAT | os.O_WRONLY))
    subprocess.run(['zip', '-qr', 'd.zip', 'd'], cwd=top, check=True)
    env = dict(PATH=os.environ['PATH'], LANG='C.UTF-8', HOME=top + '/home')
    wrong, slowest = 0, (0, '')
    for c, rows in CASES:
        took = []
        for _ in range(2):  # the better of two, because something else may be running
            start = time.monotonic()
            out = subprocess.run(['bash', '--norc', '-c', ASK, 'x', c], cwd=top, env=env, capture_output=True, text=True).stdout
            took.append(time.monotonic() - start)
        ms = round(min(took) * 1000)
        slowest = max(slowest, (ms, c))
        missing = [r for r in rows if r not in out]
        if missing or ms > 900:
            wrong += 1
            print(f'  WRONG {c} | {ms} ms | not there: {missing} | ' + re.sub(r'\n', ' | ', out)[:400])
print(f'100,000 files: {len(CASES) - wrong} of {len(CASES)} previews right, the slowest took {slowest[0]} ms ({slowest[1]})')
sys.exit(bool(wrong))
