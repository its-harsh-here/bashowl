"""bashowl must never run sudo or one of its relatives. The tests put these in front of the real ones while they ask for a preview: each only writes down that it was called."""

import os

NAMES = ('sudo', 'doas', 'su', 'runuser', 'pkexec', 'run0', 'sudoedit')


def make(folder, names=NAMES, keep_cwd=True):
    """Makes them in folder/fakes, which then goes first in PATH, and returns that folder."""
    at = folder + '/fakes'
    os.makedirs(at)
    log = open(at + '/called', 'w')
    os.chmod(at + '/called', 0o666)
    log.close()
    for n in names:
        with open(f'{at}/{n}', 'w') as f:  # the engine looks into pkexec for this option
            f.write(f'#!/bin/sh\n# {"keep-cwd" if keep_cwd else ""}\necho "$0 $*" >> {at}/called\n')
        os.chmod(f'{at}/{n}', 0o755)
    os.chmod(at, 0o755)
    return at


def called(folder):
    return open(folder + '/fakes/called').read().splitlines()
