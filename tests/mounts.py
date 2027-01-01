#!/usr/bin/env python3
"""What do rm, find -delete, rmdir, mv, sed -i, gzip and zip do to a folder where a disk is attached, or to a file that is? Each preview is compared with a real run, in a container with two small disks in memory and two attached files.

    python3 tests/mounts.py                  Debian 13
    python3 tests/mounts.py 12 testing       other systems; the names are in tests/images.py
"""

import concurrent.futures, os, shutil, subprocess, sys, tempfile
import images

SRC = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'src')
TOOL = shutil.which('docker' if not os.getuid() else 'podman') or shutil.which('docker') or sys.exit('This needs podman or docker.')
CASES = {  # command: a row the preview must have
    'rm -rf box': 'what is on the disks attached at box/blank, box/in/disk goes too',
    'rm -r box box/in': 'disks or folders are attached at box/blank, box/in/disk, so these stay',
    'rm -rf --one-file-system box': 'disks or folders are attached at box/blank, box/in/disk, so these stay',
    'rm -rf box/in/disk': 'box/in/disk is where a disk or folder is attached, so it stays',
    'rm -rf box/in/disk/': 'box/in/disk is where a disk or folder is attached, so it stays',
    'rm -rf box//': 'what is on the disks attached at box//blank, box//in/disk goes too',
    'rm -rf box/blank box/f': '',  # rm before 9.0 leaves out the file after an empty disk
    'rm -rf box/f box/blank': 'box/blank is where a disk or folder is attached, so it stays',
    'rm -d box/blank box/free': 'box/blank is where a disk or folder is attached, so it stays',
    'rm -r box box/f': '',
    'rm -rf box/free': '',
    'rm -rf --preserve-root=all box': 'no preview: --preserve-root=all with attached disks is not covered yet',
    'rm -rf --preserve-root=all box/free': '',
    'find box -delete': 'disks or folders are attached at box/',
    'find box/in -delete': 'box/in/disk is where a disk or folder is attached, so it stays',
    'find box/in -xdev -delete': 'folders that still hold other files stay',
    'find box -type d -empty -delete': 'box/blank is where a disk or folder is attached, so it stays',
    'find box/free -delete': '',
    'find pin -delete': 'disks or folders are attached at pin/',  # the disk decides which comes first
    'find pin -name file -delete': 'pin/file is where a disk or folder is attached, so it stays',
    'sed -i s/o/0/ pin/file pin/free': 'pin/file is attached from somewhere else, so sed cannot replace it and stops there',
    'sed -i.bak s/o/0/ pin/file': 'pin/file is attached from somewhere else, so sed cannot replace it and stops there',
    'sed -i.bak s/o/0/ pin/free pin/mine': 'pin/mine.bak is attached from somewhere else, so sed cannot replace it and stops there',
    'rm -f pin/file': 'pin/file is attached from somewhere else, so it stays',
    'rm -f pin/file pin/free': 'deletes 1 file (4 B): pin/free',
    'rm pin/file && mv pin/free x': 'so the part after && will not run',
    'rm -rf pin': 'deletes 2 files (8 B): pin/',
    'rm -r pin/file pin': 'disks or folders are attached at pin/file, pin/mine.bak, so these stay',
    'unlink pin/file': 'pin/file is attached from somewhere else, so unlink cannot delete it',
    'shred -u pin/file pin/free': 'pin/file is attached from somewhere else, so shred cannot delete it',
    'mv pin/free pin/file': 'no preview: pin/file is attached from somewhere else, so mv',
    'mv pin/file pin/new': 'no preview: pin/file is attached from somewhere else, so mv',
    'mv -b pin/free pin/file': 'no preview: pin/file is attached from somewhere else, so mv',
    'mv -T box/free box/blank': 'no preview: box/blank is attached from somewhere else, so mv',
    'mv pin box': 'moves pin to box/pin',  # what is attached moves along
    'mv pin box/blank': 'no preview: something is attached inside pin, and box/blank/ is on another disk',
    'cp pin/free pin/file': 'overwrites 1 file',  # writing into it works
    'cp --remove-destination pin/free pin/file': 'no preview: pin/file is attached from somewhere else, so cp',
    'cp -b pin/free pin/file': 'no preview: pin/file is attached from somewhere else, so cp',
    'cp -sf /work/pin/free pin/file': 'no preview: pin/file is attached from somewhere else, so cp',
    'ln -sf free pin/file': 'no preview: pin/file is attached from somewhere else, so ln',
    'install pin/free pin/file': 'no preview: pin/file is attached from somewhere else, so install',
    'tar xf file.tar -C pin': 'no preview: pin/file is attached from somewhere else, so tar',
    'tar xf file.tar -C pin --overwrite': 'overwrites 1 file',
    'tar cf pin/new.tar --remove-files pin/file pin/free': 'no preview: pin/file is attached from somewhere else, so tar',
    'tar cf pin/mine --backup=simple --suffix=.bak pin/free': 'no preview: pin/mine.bak is attached from somewhere else, so tar',
    'rmdir box/free box/blank': 'box/blank is where a disk is attached, so rmdir cannot delete it',
    'mv --no-copy box/f box/in/disk': 'box/in/disk/f is on another disk, so mv will refuse',
    'cp -l box/f box/in/disk': 'box/f is on another disk, so it cannot get a second name there',
    'ln box/f box/in/disk': 'box/f is on another disk, so it cannot get a second name there',
    'mv box/f box/in/disk': '',
    'gzip pin/file': 'no preview: pin/file is attached from somewhere else, so gzip cannot delete, move or replace it',
    'zstd --rm pin/free pin/file': 'no preview: pin/file is attached from somewhere else',
    'zip -m box/new pin/file': 'no preview: pin/file is attached from somewhere else, so zip cannot',
    'xz -k pin/file': 'creates 1 file: pin/file.xz',
    'gzip -r box': 'creates 9 files',
    'zip -qrm pin/new box/a box/in/disk/d': 'deletes 2 files',
}
RUN = '''cd /work || exit; echo f > box/f; for f in a b c d e g h; do echo $f > box/$f; done; echo d > box/in/disk/d; mkdir box/free; for f in free mine; do echo foo > pin/$f; done; mkdir t; echo new > t/file; tar cf file.tar -C t file
enable -f /opt/bashowl/bashowl.so bashowl && bashowl on /opt/bashowl/engine.bash
bashowl explain "$1"; echo ==; BASHOWL_RAW=1; bashowl explain "$1"; echo ==; now() { find box pin 2>/dev/null | sort; echo ==; find box pin -type f -exec md5sum {} + 2>/dev/null | sort; echo ==; }; now; eval "$1" 2>/dev/null </dev/null; now'''


def check(system, line, row):
    with tempfile.TemporaryDirectory(prefix='bashowl-') as mine:
        disks = [x for p in ('in/disk', 'blank') for x in ('--tmpfs', f'/work/box/{p}:mode=777')]
        for p in ('file', 'mine.bak'):  # a single file can be attached too
            with open(f'{mine}/{p}', 'w') as f:
                f.write(f'foo in {p}\n')
            disks += ['-v', f'{mine}/{p}:/work/pin/{p}:z']
        run = subprocess.run([TOOL, 'run', '--rm', '--network', 'none', *disks, '-v', f'{SRC}:/opt/bashowl:ro,z', f'bashowl-test:{system}', 'bash', '--norc', '-c', RUN, 'x', line], capture_output=True, text=True)
    shown, raw, before, old, after, new_, *_ = run.stdout.split('==\n')
    if 'too old for' in shown and '--no-copy' in line:
        return ''
    if row not in shown:
        return f'the row "{row}" is missing: {shown!r}'
    if 'no preview' in shown:
        return ''
    was, now = set(before.split()), set(after.split())
    said = [l.split('\t') for l in raw.splitlines()]
    gone = {os.path.normpath(l[1]) for l in said if l[0] in ('del', 'move')}
    new = {os.path.normpath(l[-1]) for l in said if l[0] in ('make', 'move', 'back')} - was
    other = {os.path.normpath(l[1]) for l in said if l[0] in ('over', 'chg')}
    whole = tuple(os.path.normpath(p) + '/' for l in said if l[0] == 'move' for p in l[1:])  # what is in a folder moves along
    top = lambda names: {x for x in names if not x.startswith(whole)}
    a, b = (dict(reversed(l.split()) for l in text.splitlines()) for text in (old, new_))
    changed = {x for x in a if x in b and a[x] != b[x]}
    real = top(was - now), top(now - was), changed
    return '' if (gone, new, other) == real else 'said {} gone, {} new and {} changed, really {}, {} and {}'.format(gone, new, other, *real)


bad = 0
for system in sys.argv[1:] or ['13']:
    images.build(TOOL, f'bashowl-test:{system}')
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        said = pool.map(lambda c: check(system, *c), CASES.items())
        misses = [f'  WRONG {line}: {r}' for line, r in zip(CASES, said) if r]
    print(f'bashowl-test:{system}: {len(CASES) - len(misses)} of {len(CASES)} previews next to attached disks right', *misses, sep='\n')
    bad += len(misses)
sys.exit(bool(bad))
