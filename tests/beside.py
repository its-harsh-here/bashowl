"""bashowl next to bash-completion, fzf, starship, bash-preexec and ble.sh, loaded before and after each of them.

python3 tests/beside.py --image bashowl-test:13    in a throwaway container (podman or docker)

Two shells load the same tool, and only one of them loads bashowl. Both get the same keys. After every step their screens
must be the same, except for the preview below the line, and the preview must be the right one.
tests/mirror.py --beside presses random keys in the same way.
"""

import os, sys, time
from concurrent.futures import ProcessPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import live

if not os.path.isdir('/opt/tools'):
    sys.exit('The other tools are only in the test images: python3 tests/beside.py --image bashowl-test:13')

MV, MOVED = 'mv draft.txt notes.txt', ['  moves draft.txt to notes.txt', '  overwrites 1 file (5.2 KB): notes.txt']
GONE = '\x05\x15'  # empties the line


class Pair:
    """Two shells with the same tool: a without bashowl, b with it."""

    def __init__(s, tool, order, extra=''):
        s.C, s.bad, s.passed = live.setup(''), [], 0
        first, late = (live.TOOLS[tool], '') if order == 'before' else ('', live.TOOLS[tool])
        k = dict(ps1='$ ', extra=extra + first, late=late)
        s.a, s.b = live.T(s.C, plugin=False, **k), live.T(s.C, **k)
        s.step('a new terminal', '')

    def step(s, what, keys, want=[], has='', lim=6):
        """Sends the keys to both and waits until the screens agree and the rows under the line are exactly these."""
        for key in keys if isinstance(keys, list) else [keys]:
            for t in (s.a, s.b):
                t.type(key) if key.isprintable() else t.send(key)
            for t in (s.a, s.b):
                t.pump(0.15)
        end = time.time() + lim
        while True:
            same, rest, _ = live.compare(s.a, s.b, 26)
            if (same and rest == want and has in s.b.text()) or time.time() > end:
                break
            for t in (s.a, s.b):
                t.pump(0.1)
        s.check(what, same and rest == want and has in s.b.text())

    def check(s, what, good):
        s.passed += good
        if not good:
            both = [(n, '\n'.join('      | ' + l for l in t.text().split('\n'))) for n, t in (('without', s.a), ('with', s.b))]
            s.bad.append(what + ''.join(f'\n    {n} bashowl:\n{x}' for n, x in both))

    def close(s):
        s.a.close(), s.b.close()


def fzf(p):
    p.step('a preview before Ctrl-R', MV, MOVED)
    p.step('Ctrl-R opens the history of fzf', '\x12', has='mv draft.txt notes.txt')
    p.step('Ctrl-C closes it, and the preview is back', '\x03', MOVED)
    p.step('Ctrl-T opens the files', [GONE, 'mv draft.txt ', '\x14'], has='app.conf')
    p.step('Enter puts the chosen file in the line', ['notes', '\r'], MOVED, has=MV)
    p.step('Alt-C opens the folders over the preview', '\x1bc', has='build')
    p.step('Escape closes them, and the preview is back', '\x1b', MOVED)
    p.step('Alt-C changes the folder, and the preview follows', ['\x1bc', 'src', '\r'], ['  draft.txt does not exist'])
    p.step('back', [GONE, 'cd ..', '\r'])
    p.step('** and Tab open the files', ['rm notes**', '\t'], has='notes.txt')
    p.step('Escape leaves the line as it was', '\x1b', ['  deletes 1 file (5.2 KB): notes.txt'])


def completion(p):
    p.step('Tab completes an option', ['sed --in-pl', '\t', '\x7f s/foo/bar/ app.conf'], ['  changes 2 lines in 1 file: app.conf', '    - host=foo', '    + host=bar'], has='--in-place s/')
    p.step('Tab twice lists the options', [GONE, 'sed --s', '\t', '\t'], ['  no preview: --s could be short for several options'], has='--separate')


def everyday(tool, order):
    p = Pair(tool, order)
    p.step('a preview', MV, MOVED)
    p.step('Ctrl-C drops it', '\x03')
    p.step('a command that fails', ['false', '\r'])
    p.step('a command with output', ['echo one two', '\r'], has='\none two')
    p.step('Tab, and the preview follows', ['mv dra', '\t', 'not', '\t'], MOVED, has=MV)
    p.step('Ctrl-L keeps it', '\x0c', MOVED)
    if tool in ('bash-completion', 'all four'):
        p.step('ready for options', GONE)
        completion(p)
    if tool in ('fzf', 'all four'):
        p.step('ready for fzf', GONE)
        fzf(p)
    p.step('a clean screen', [GONE, '\x0c'])
    p.step('the last row of the window', ['seq 40', '\r'])
    p.step('a preview there', MV, MOVED)
    p.step('gone again', GONE)
    p.step('Enter runs the command once', ['touch $$; mv $$ $$.new', '\r'])
    p.check('and really runs it', all(os.path.exists(f'{p.C}/{t.pid}.new') for t in (p.a, p.b)))
    if tool in ('bash-preexec', 'all four'):
        a, b = (open(f'{live.own()}/home/ran.{t.pid}').read() for t in (p.a, p.b))
        p.check('bash-preexec saw exactly what was entered', a == b and 'echo one two' in a and MV not in a)
    p.step('bashowl off', ['bashowl off 2>/dev/null', '\r', MV])
    p.close()
    return p


def ble(tool, order):
    p = Pair(tool, order, 'sleep 2;')  # as slow as a busy computer, so that the first look at the screen is always too early
    for t in (p.a, p.b):
        t.wait(lambda x: '$' in x.split('\n'), 20)  # the prompt comes after everything that is said while loading
    said = 'bashowl shows nothing while ble.sh draws the line' in p.b.text()
    p.bad, p.passed = [], 0  # the two may start with other messages; from Ctrl-L on they must be the same
    p.check('it says so in a new terminal, when ble.sh is there first', said == (order == 'before'))
    p.step('a clean screen', '\x0c')
    p.step('nothing is drawn', MV, has=MV)
    p.step('Alt and arrow keys', ['\x1bb', '\x1b[D', '\x1b[C'], has=MV)
    p.step('a command', [GONE, 'echo one two', '\r'], has='one two')
    p.b.type('bashowl status'), p.b.send('\r')
    p.check('bashowl status says why', p.b.wait(lambda x: "on, but can't show anything while ble.sh draws the line" in x, 6) is not None)
    for line in 'ble-detach', '':  # ble.sh then puts "stty sane" in the line, for you to enter
        p.b.type(line), p.b.send('\r'), p.b.pump(1)
    p.b.type(MV)
    p.check('after ble-detach the previews are back', p.b.wait(lambda x: '\n'.join(MOVED) in x, 6) is not None)
    p.close()
    return p


def run(job):
    p = (ble if job[0] == 'ble.sh' else everyday)(*job)
    return job, p.passed, p.bad


if __name__ == '__main__':
    name, wrong = live.system(''), 0
    with ProcessPoolExecutor(4) as pool:
        for (tool, order), passed, bad in pool.map(run, [(t, o) for t in live.TOOLS for o in ('before', 'after')]):
            print(f'{name} | {tool}, loaded {order} bashowl: {passed} of {passed + len(bad)} checks pass')
            for x in bad:
                print('  FAILED', x)
            wrong += len(bad)
    sys.exit(bool(wrong))
