"""Builds the test images from tests/Dockerfile, for every test that takes --image bashowl-test:NAME."""

import os, subprocess, sys

DEBIAN, OTHERS = ['12', '13', 'testing'], ['ubuntu-22.04', 'ubuntu-24.04', 'fedora']  # the systems we test on; fedora is the newest one
RUN0 = ['13', 'testing', 'fedora']  # run0 came with systemd 256


def booted(tool):
    """What a container needs so that systemd can run in it, and the command that starts it."""
    if tool.endswith('podman'):
        return ['--systemd=always'], ['/sbin/init']
    return ['--cap-add', 'SYS_ADMIN', '--security-opt', 'seccomp=unconfined', '--security-opt', 'apparmor=unconfined', '--cgroupns=host', '--tmpfs', '/run', '--tmpfs', '/tmp:exec,mode=1777'], ['/start']


def build(tool, image):
    """Builds bashowl-test:NAME. Leaves any other image alone, and says whether it was one of ours."""
    if not image.startswith('bashowl-test:'):
        return False
    name = image.split(':')[1]
    if name.endswith('-run0'):  # the same with systemd, on top of that one
        build(tool, image[:-5])
        here = os.path.dirname(os.path.abspath(__file__))
        if subprocess.run([tool, 'build', '-q', '--network=host', f'--build-arg=BASE={image[:-5]}', '-t', image, '-f', here + '/Dockerfile.run0', here], stdout=subprocess.DEVNULL).returncode:
            sys.exit(f'Could not build {image} from tests/Dockerfile.run0.')
        return True
    base = 'debian:' + name if name in DEBIAN else name.replace('-', ':')
    here = os.path.dirname(os.path.abspath(__file__))
    args = [f'--build-arg=BASE={base}', f'--build-arg=WHO={os.getuid() or 65534}']  # root's tests go on as nobody
    if subprocess.run([tool, 'build', '-q', '--network=host', *args, '-t', image, '-f', here + '/Dockerfile', here], stdout=subprocess.DEVNULL).returncode:
        sys.exit(f'Could not build {image} from tests/Dockerfile. It needs to reach the package servers of {base}.')
    return True
