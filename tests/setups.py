"""Real people's setups: options, traps, aliases, functions and prompts.

python3 tests/setups.py
python3 tests/setups.py --image bashowl-test:13    inside a throwaway Debian (podman or docker)
sudo python3 tests/setups.py FOLDER    inside an unpacked Debian system, with chroot
"""

import sys, os, time, shutil, tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import live

deb = sys.argv[1] if len(sys.argv) > 1 else ''
D = live.setup(deb)
C = D[len(deb) :]
name = live.system(deb)
res = []


def case(n, extra, typed='mv draft.txt notes.txt', want='overwrites 1 file', ps1=r'\W $ ', after=None, **k):
    t = live.T(C, deb, extra=extra, ps1=ps1, **k)
    t.type(typed)
    t.pump(0.35)
    x = t.text()
    good = want in x
    if after:
        good = good and after(t)
    res.append((n, good))
    if not good:
        print('  FAILED', n, '\n    ' + x.replace('\n', '\n    '))
    t.close()


trapfile = C + '/trap-ran'
case('set -u', 'set -u;')
case('set -u with a missing variable', 'set -u;', 'mv $nope notes.txt', 'is not set, so bash will stop')
case(
    'set -T, DEBUG and RETURN traps never fire while typing',
    f"set -T; trap 'touch {trapfile}' DEBUG RETURN;",
    after=lambda t: (os.path.exists(D + '/trap-ran') and os.utime(D + '/trap-ran', (1, 1)) is None)
    and (t.type(' ') or t.pump(0.3) or True)
    and os.path.getmtime(D + '/trap-ran') == 1,
)
case(
    'set -E and an ERR trap',
    f"set -E; trap 'touch {C}/err-ran' ERR;",
    'mv nofile x',
    'nofile does not exist',
    after=lambda t: not os.path.exists(D + '/err-ran'),
)
case('an EXIT trap', f"trap 'touch {C}/exit-ran' EXIT;", after=lambda t: not os.path.exists(D + '/exit-ran'))
case(
    'set -e',
    'set -e;',
    after=lambda t: (t.send('\x03'), t.pump(0.2), t.type('echo alive'), t.send('\r'), t.pump(0.2))
    and 'alive' in t.lines(),
)
case('IFS=:', "IFS=:; z=draft.txt:app.log;", 'cp $z build', 'creates 2 files: build/draft.txt  build/app.log')
case('nocasematch', 'shopt -s nocasematch;', 'hostname -F x', 'no preview for hostname yet')
case('nullglob', 'shopt -s nullglob;')
case('failglob', 'shopt -s failglob;')
case(
    'dotglob, globstar, extglob',
    'shopt -s dotglob globstar extglob;',
    'cp !(*.txt|*.log|build|src|trap-ran) build',
    'creates 1 file: build/app.conf',
)
case('set -f', "set -f;", "cp *.log build", '*.log')
case('set -o posix after loading', '', late='set -o posix')
case('set -k', 'set -k;', want='no preview: set -k is on')
case(
    'options and aliases set after loading',
    '',
    late='shopt -u extglob interactive_comments; shopt -s expand_aliases; alias local=false find=false declare=false',
)
case(
    'TERM set after loading',
    '',
    late='export TERM=xterm-256color',
    after=lambda t: (t.send('\x0c'), t.pump(0.3))
    and t.lines()[0] == 'project $ mv draft.txt notes.txt'
    and t.text().count('overwrites') == 1,
)
case(
    'aliases for the tools it uses',
    "shopt -s expand_aliases; alias find=fd sed='sed -n' diff='diff --color=always' stat=false tar=false ps=false realpath=false; ",
    "chmod -R 700 build",
    'permissions on 2 files and 2 folders',
)
case(
    'functions for the tools it uses',
    "find() { echo no; }; stat() { echo no; }; diff() { echo no; }; ",
    "sed -i 's/foo/bar/' app.conf",
    'changes 2 lines',
)
few = live.own(deb) + '/home/few'  # a small system, such as the Fedora container image, has no diff
os.mkdir(deb + few)
for tool in os.listdir(deb + '/usr/bin'):
    if tool != 'diff':
        os.symlink('/usr/bin/' + tool, f'{deb}{few}/{tool}')
case('no diff on this computer', f'PATH={few};', "sed -i 's/foo/bar/' app.conf", 'no preview: this needs diff')
case('your own mv function', "mv() { command mv -i \"$@\"; };", want='function of your own')
case('alias mv=mv -i', "alias mv='mv -i';", want='it will ask before overwriting')
case('two-line prompt', '', ps1=r'\n\[\e[1m\]\w\[\e[0m\]\n> ')
case('prompt that runs a command', '', ps1=r'$(echo x) \t $ ')
case('PROMPT_COMMAND', "PROMPT_COMMAND='history -a; printf \"\\e]0;title\\a\"';")
case(
    'vi mode',
    'set -o vi;',
    after=lambda t: (t.send('\x1b'), t.pump(0.6), t.send('0'), t.pump(0.2), t.send('x'), t.pump(0.3))
    and 'v draft.txt notes.txt' in t.text()
    and 'overwrites' not in t.text(),
)
for key, sent in (r'\ex', '\x1bx'), (r'\e[15~', '\x1b[15~'):
    case(
        f'a key of your own that runs a command: {key}',
        f"""bind -x '"{key}": echo hello';""",
        after=lambda t: (t.send(sent), t.pump(0.5))
        and [l for l in t.lines() if l][:2] == ['hello', '$ mv draft.txt notes.txt']
        and t.text().count('overwrites 1 file') == 1,
        ps1='$ ',  # shorter than our rows, so that nothing of them hides behind the line
    )
case('history off', 'set +H; set +o history;', 'mv draft.txt "a!b"', 'moves draft.txt to a!b')
case('narrow window', '', cols=34, rows=8, want='overwrites 1')
case('three-row window', '', cols=60, rows=3, want='moves draft.txt', ps1='$ ')
case(
    'dumb terminal stays off',
    'export TERM=dumb;',
    'bashowl status',
    'status',
    after=lambda t: 'overwrites' not in t.text(),
)


def copy():  # the program in a folder of its own, where a test can change it
    to = tempfile.mkdtemp(dir=deb + live.own(deb))
    for f in ('bashowl.so', 'engine.bash', 'commands.txt', 'bashowl.bash'):
        shutil.copy(f'{live.SRC}/{f}', to)
    shutil.copytree(live.SRC + '/rules', to + '/rules')
    return to, to[len(deb) :]


full, inside = copy()
os.makedirs(D + '/trap/rules')
for f in os.listdir(full + '/rules'):
    open(f'{D}/trap/rules/{f}', 'w').write(f'touch {C}/foreign-rule-ran\n')
case(
    'loaded with a relative path, next to a folder "rules" of somebody else',
    f'cd {inside}; . ./bashowl.bash; cd {C}/trap; ',
    'mv ../draft.txt ../notes.txt',
    'overwrites 1 file',
    after=lambda t: not os.path.exists(D + '/foreign-rule-ran'),
    plugin=False,
)
for what, change, want in (
    ('a rule that is missing', lambda: os.remove(full + '/rules/mv.bash'), "no preview: bashowl's rule for mv is missing or damaged"),
    ('a rule that is damaged', lambda: open(full + '/rules/mv.bash', 'w').write('_owl_mv() { ('), "no preview: bashowl's rule for mv is missing or damaged"),
    ('an update while the shell is open', lambda: open(full + '/engine.bash', 'a').write('# new\n'), 'no preview: bashowl was updated or removed, so open a new terminal'),
    ('bashowl removed while the shell is open', lambda: shutil.rmtree(full), 'no preview: bashowl was updated or removed, so open a new terminal'),
):
    full, inside = copy()
    t = live.T(C, deb, plugin=False, extra=f'. {inside}/bashowl.bash')
    t.pump(0.4)
    change()
    t.type('mv draft.txt notes.txt')
    t.pump(0.4)
    res.append((what, want in t.text()))
    t.close()
t = live.T(C, deb, plugin=False)
t.type(f". {'/opt/owl' if deb else live.SRC}/bashowl.bash")
t.send('\r')
t.pump(0.4)
t.type('mv draft.txt notes.txt')
t.pump(0.4)
res.append(('switched on by hand at the prompt', 'overwrites 1 file' in t.text()))
t.close()
t = live.T(C, deb)
t.send('\x1b[200~mv draft.txt notes.txt\x1b[201~')
t.pump(0.4)
res.append(('pasted text is previewed', 'overwrites 1 file' in t.text()))
t.close()
t = live.T(C, deb)
t.send('\x1b[200~cp draft.txt new\nmv app.log x\x1b[201~')
t.pump(0.4)
res.append(('two pasted lines are not read as one', 'no preview: more than one line' in t.text() and 'creates' not in t.text()))
t.close()
t = live.T(C, deb)
t.send('mv draft.txt notes.txt')
t.pump(0.4)
res.append(('very fast typing ends with the right preview', 'overwrites 1 file' in t.text()))
t.close()
t = live.T(C, deb)
t.send('echo one\recho two\rmv nofile x')
t.pump(0.6)
x = t.text()
res.append(('type-ahead is not lost', 'one' in t.lines() and 'two' in t.lines() and 'nofile does not exist' in x))
t.close()
t = live.T(C, deb)
t.type('sleep 30 &')
t.send('\r')
t.pump(0.2)
t.type('mv draft.txt notes.txt')
t.pump(0.2)
t.clear()
t.type('jobs')
t.send('\r')
t.pump(0.2)
x = t.text()
res.append(('background jobs untouched', 'Running' in x and 'sleep 30' in x))
t.type('fg')
t.send('\r')
t.pump(0.2)
t.send('\x1a')
t.pump(0.3)
res.append(('fg and Ctrl-Z still work', 'Stopped' in t.text()))
t.type('kill %1')
t.pump(0.1)
t.send('\r')
t.pump(0.2)
t.close()
if os.path.exists(deb + '/etc/skel/.bashrc'):
    rc = live.own(deb) + '/home/rc-default'
    load = f"\nsource {'/opt/owl' if deb else live.SRC}/bashowl.bash\n"
    open(deb + rc, 'w').write(open(deb + '/etc/skel/.bashrc').read() + load)
    t = live.T(C, deb, rc=rc)
    t.pump(0.3)
    t.type('mv draft.txt notes.txt')
    t.pump(0.3)
    res.append(("the system's own default .bashrc", 'overwrites 1 file' in t.text()))
    t.close()
print(name, '|', sum(b for _, b in res), 'of', len(res), 'setups pass', [a for a, b in res if not b])
sys.exit(not all(b for _, b in res))
