"""Writes the tables in docs/coverage.md and the numbers in README.md from src/commands.txt, the one list of all commands.

    python3 tools/lists.py            write them (also "make lists")
    python3 tools/lists.py --check    change nothing, and fail when they are out of date (part of "make check")

Only what stands between "<!-- made by make lists: NAME -->" and "<!-- end -->" is written. The rest of both pages is written by hand.
"""

import glob, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KINDS = {
    '1': 'Changes things, and reading shows what',
    '2': 'Can be asked to simulate',
    '3': 'Can be looked up',
    '4': 'Only reads, or changes only this shell',
    '5': 'Runs other code, or does what you decide inside it',
}
STATUS = ('yes', 'partly', 'no')
# src/engine.bash steps over these and looks at the command behind them, so they have no file in src/rules/
IN_FRONT = {'builtin', 'command', 'doas', 'env', 'nohup', 'sudo'}


def read():
    """The commands in each of the two parts, and what is wrong with the list."""
    parts, bad, seen, last = [[], []], [], {}, ''
    part = -1
    for n, l in enumerate(open(ROOT + '/src/commands.txt').read().splitlines(), 1):
        if l.startswith(('# In ', '# Not ')):
            part, last = part + 1, ''
        if not l or l.startswith('# '):
            continue
        name, kind, status, package, note = (l.split(None, 4) + [''] * 5)[:5]
        where = f'src/commands.txt, line {n}: '
        if kind not in KINDS or status not in STATUS or not package or part not in (0, 1):
            bad.append(where + f'"{l}" should be: name, kind 1 to 5, yes or partly or no, package, note')
            continue
        if name in seen:
            bad.append(where + f'{name} is already in line {seen[name]}')
        elif name.lower() < last:
            bad.append(where + f'{name} belongs further up, in the order of the alphabet')
        if kind == '4' and status != 'yes':
            bad.append(where + f'{name} changes nothing (kind 4), so showing nothing is right, and that is "yes"')
        seen[name], last = n, name.lower()
        parts[part].append((name, kind, status, package, note))
    return parts, bad


def compare(commands):
    """The files in src/rules/ and the list have to say the same."""
    bad, known = [], {c[0]: c for c in commands}
    rules = {os.path.basename(f)[:-5]: f for f in glob.glob(ROOT + '/src/rules/*.bash')}
    for name, f in sorted(rules.items()):
        kind = re.search(r'^# kind: (.*)', open(f).read(), re.M)
        if name not in known:
            bad.append(f'{name} has a file in src/rules/, but no line in src/commands.txt')
        elif not kind or kind[1] != known[name][1]:
            bad.append(f'{name} is kind {known[name][1]} in src/commands.txt, but kind {kind and kind[1]} in src/rules/{name}.bash')
        elif known[name][2] == 'no':
            bad.append(f'{name} has a file in src/rules/, but src/commands.txt says "no"')
    for name, kind, status, *_ in commands:
        if kind != '4' and status != 'no' and name not in rules and name not in IN_FRONT:
            bad.append(f'src/commands.txt says "{status}" for {name}, but there is no src/rules/{name}.bash')
    return bad


def count(commands, kinds='12345'):
    return [sum(c[1] in kinds and c[2] == s for c in commands) for s in STATUS]


def table(commands):
    rows = ['| Command | Package | Kind | Today | Note |', '|---|---|---|---|---|']
    for name, kind, status, package, note in commands:
        package = 'bash (built in)' if package == 'built-in' else package.replace('*', ' *')
        rows.append(f'| `{name}` | {package} | {kind} | {status} | ' + note.replace('|', r'\|') + ' |')
    return '\n'.join(rows)


def texts(standard, more):
    numbers = ['| Kind | What it means | yes | partly | no |', '|---|---|---|---|---|']
    numbers += [f'| {k} | {v} | ' + ' | '.join(map(str, count(standard, k))) + ' |' for k, v in KINDS.items()]
    numbers += [f'| | **All {len(standard)}** | ' + ' | '.join(f'**{n}**' for n in count(standard)) + ' |']
    both = standard + more
    yes, partly, no = count(both, '1235')
    return {
        'docs/coverage.md': {
            'numbers': '\n'.join(numbers),
            'standard': table(standard),
            'more': '{} commands: {} yes, {} partly, {} no.\n\n'.format(len(more), *count(more)) + table(more),
        },
        'README.md': {
            'numbers': f'Our list has {len(both)} commands: all that a standard Debian 13 installs, and {len(more)} more. {count(both, "4")[0]} of them change nothing,\n'
            f'so showing nothing is right. Of the other {yes + partly + no}, {yes or "none"} are complete, {partly} are previewed but not with every option, and for {no}\n'
            'one line says that there is no preview yet. [docs/coverage.md](docs/coverage.md) has them all.',
        },
    }


(standard, more), bad = read()
bad = bad or compare(standard + more)
if bad:
    sys.exit('\n'.join(bad))
for page, parts in texts(standard, more).items():
    old = new = open(f'{ROOT}/{page}').read()
    for name, text in parts.items():
        begin = f'<!-- made by make lists: {name} -->\n'
        if new.count(begin) != 1 or '<!-- end -->' not in new.split(begin)[1]:
            sys.exit(f'{page}: the lines "{begin.strip()}" and "<!-- end -->" are not both there once')
        before, rest = new.split(begin)
        new = before + begin + '\n' + text + '\n\n' + rest[rest.index('<!-- end -->') :]
    if new != old and '--check' in sys.argv:
        bad.append(f'{page} is not what src/commands.txt says. Run "make lists"')
    elif new != old:
        open(f'{ROOT}/{page}', 'w').write(new)
if bad:
    sys.exit('\n'.join(bad))
print(f'{len(standard + more)} commands in the list, and docs/coverage.md and README.md say the same')
