#!/usr/bin/env python3
"""What do rm, find -delete, rmdir, mv and sed -i do to a folder where a disk is attached, or to a file that is? Each preview is compared with a real run, in a container with two small disks in memory and two attached files.

    python3 tests/mounts.py                  Debian 13
    python3 tests/mounts.py 12 testing       other systems; the names are in tests/images.py
"""

import os, shutil, subprocess, sys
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
    'rmdir box/free box/blank': 'box/blank is where a disk is attached, so rmdir cannot delete it',
    'mv --no-copy box/f box/in/disk': 'box/in/disk/f is on another disk, so mv will refuse',
    'cp -l box/f box/in/disk': 'box/f is on another disk, so it cannot get a second name there',
    'ln box/f box/in/disk': 'box/f is on another disk, so it cannot get a second name there',
    'mv box/f box/in/disk': '',
}
RUN = '''cd /work || exit; echo f > box/f; for f in a b c d e g h; do echo $f > box/$f; done; echo d > box/in/disk/d; mkdir box/free; for f in free mine; do echo foo > pin/$f; done
enable -f /opt/bashowl/bashowl.so bashowl && bashowl on /opt/bashowl/engine.bash
bashowl explain "$1"; echo ==; BASHOWL_RAW=1; bashowl explain "$1"; echo ==; find box pin | sort; echo ==; eval "$1" 2>/dev/null; find box pin 2>/dev/null | sort'''


def check(system, line, row):
    disks = [x for p in ('in/disk', 'blank') for x in ('--tmpfs', f'/work/box/{p}:mode=777')]
    disks += [x for p in ('file', 'mine.bak') for x in ('-v', f'{SRC}/commands.txt:/work/pin/{p}:ro,z')]  # a single file can be attached too
    run = subprocess.run([TOOL, 'run', '--rm', '--network', 'none', *disks, '-v', f'{SRC}:/opt/bashowl:ro,z', f'bashowl-test:{system}', 'bash', '--norc', '-c', RUN, 'x', line], capture_output=True, text=True)
    shown, raw, before, after = run.stdout.split('==\n')
    if 'too old for' in shown and '--no-copy' in line:
        return ''
    if row not in shown:
        return f'the row "{row}" is missing: {shown!r}'
    if 'no preview' in shown:
        return ''
    was = set(before.split())
    said = [l.split('\t') for l in raw.splitlines()]
    gone = {os.path.normpath(l[1]) for l in said if l[0] in ('del', 'move')}
    new = {os.path.normpath(l[-1]) for l in said if l[0] in ('make', 'move', 'back')} - was
    after = set(after.split())
    return '' if (gone, new) == (was - after, after - was) else f'said {gone} gone and {new} new, really {was - after} and {after - was}'


bad = 0
for system in sys.argv[1:] or ['13']:
    images.build(TOOL, f'bashowl-test:{system}')
    misses = [f'  WRONG {line}: {r}' for line, row in CASES.items() if (r := check(system, line, row))]
    print(f'bashowl-test:{system}: {len(CASES) - len(misses)} of {len(CASES)} previews next to attached disks right', *misses, sep='\n')
    bad += len(misses)
sys.exit(bool(bad))
