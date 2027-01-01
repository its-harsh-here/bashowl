#!/usr/bin/env python3
"""Checks the Debian source package the way Debian will, in throwaway containers without network.

    python3 tests/package.py            in Debian testing (podman or docker)
    python3 tests/package.py i386       the same in a 32-bit Debian, which a 64-bit PC can run too
    python3 tests/package.py arm64 --system 13     for computers with a 64-bit ARM processor, and built in Debian 13; run it on one
    python3 tests/package.py --tag v0.9-beta1      stop unless debian/changelog is about that release

It makes the source package from the files in this folder, builds it in a clean Debian that has only what debian/control asks for, looks
at the result with lintian, installs it in a plain Debian of that version and of each newer one, and runs the tests in debian/tests in
one more. The packages end up in build/package-amd64, build/package-i386 or build/package-arm64.
"""

import argparse, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SYSTEMS = ['12', '13', 'testing']  # oldest first
parser = argparse.ArgumentParser()
parser.add_argument('arch', nargs='?', default='amd64', choices=['amd64', 'i386', 'arm64'])
parser.add_argument('--system', default='testing', choices=SYSTEMS)
parser.add_argument('--tag')
args = parser.parse_args()
ARCH = args.arch
DEBIAN = 'docker.io/i386/debian:' if ARCH == 'i386' else 'debian:'
with open(HERE + '/debian/changelog') as f:
    newest = f.readline().strip()
draft = ') UNRELEASED;' in newest
if args.tag:
    version = args.tag.removeprefix('v').replace('-', '~')  # v0.9-beta1 is 0.9~beta1 in Debian, which sorts before 0.9
    if draft or not re.match(rf'bashowl \({re.escape(version)}(\+ds)?-', newest):
        sys.exit(f'The tag {args.tag} needs version {version} at the top of debian/changelog, and not UNRELEASED. It says: {newest}')
PLATFORM = '--platform=linux/' + {'i386': '386'}.get(ARCH, ARCH)  # podman refuses a 32-bit image unless it is asked for
OUT = f'{HERE}/build/package-{ARCH}'
ROOT = not os.getuid()
TOOL = shutil.which('docker' if ROOT else 'podman') or shutil.which('docker') or sys.exit('This needs podman or docker.')
ME = '65534:65534' if ROOT else f'{os.getuid()}:{os.getgid()}'  # an ordinary user builds, as on Debian's machines


def start(image, script, user=ME):
    keep = ['--userns=keep-id'] if TOOL.endswith('podman') and user == ME else []
    run = [TOOL, 'run', PLATFORM, '--rm', '--init', '--network', 'none', '--user', user, *keep, '-e', 'HOME=/nonexistent', '-v', f'{OUT}:/out:z', '-w', '/out']
    return subprocess.Popen([*run, image, 'sh', '-euc', script], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)


def ours(name):
    return f'bashowl-package:{name}-{args.system}-{ARCH}'


def finish(what, run):
    """Waits for a container, keeps what it printed, and stops here if it failed."""
    text = run.communicate()[0]
    with open(f'{OUT}/{what}.log', 'w') as f:
        f.write(text)
    if run.returncode:
        sys.exit(f'{text[-6000:]}\n{what}: failed. All of it is in {OUT}/{what}.log')
    return text


build = [TOOL, 'build', PLATFORM, '-q', '--network=host', f'--build-arg=BASE={DEBIAN}{args.system}', f'--build-arg=NEWEST={DEBIAN}testing', '-f', HERE + '/tests/Dockerfile.package']
images = [subprocess.Popen([*build, '--target', n, '-t', ours(n), HERE + '/debian'], stdout=subprocess.DEVNULL) for n in ('builder', 'tools', 'user')]
if any([p.wait() for p in images]):
    sys.exit('Could not build the images from tests/Dockerfile.package. They need to reach deb.debian.org.')
shutil.rmtree(OUT, ignore_errors=True)
os.makedirs(OUT + '/tree/bashowl')
os.chmod(OUT, 0o777)
names = subprocess.run(['git', 'ls-files', '-coz', '--exclude-standard'], cwd=HERE, stdout=subprocess.PIPE, check=True).stdout.split(b'\0')[:-1]
for name in filter(None, names):  # what git knows or would add, with changes that are not committed yet
    name = name.decode(errors='surrogateescape')
    if os.path.exists(f'{HERE}/{name}'):
        os.makedirs(os.path.dirname(f'{OUT}/tree/bashowl/{name}'), exist_ok=True)
        shutil.copy2(f'{HERE}/{name}', f'{OUT}/tree/bashowl/{name}')

# mk-origtargz leaves out what debian/copyright excludes, exactly as it will with a release from GitHub.
finish('source', start(ours('tools'), '''
cp -r tree/bashowl /tmp/ && cd /tmp/bashowl
version=$(dpkg-parsechangelog -S Version); version=${version%-*}
tar -czf /tmp/release.tar.gz --exclude=./debian --transform "s,^\\.,bashowl-$version," .
mk-origtargz --package bashowl --version "$version" --directory /tmp --compression xz --repack --copyright-file debian/copyright /tmp/release.tar.gz
mkdir /tmp/source && tar -xJf "/tmp/bashowl_$version.orig.tar.xz" -C /tmp/source --strip-components 1
cp -r debian /tmp/source/
cd /tmp/source && dpkg-source --build .
cp /tmp/bashowl_*.orig.tar.xz /tmp/bashowl_*.debian.tar.xz /tmp/bashowl_*.dsc /out/
'''))
finish('build', start(ours('builder'), '''
mkdir /tmp/build && cp bashowl_* /tmp/build/ && cd /tmp/build
dpkg-source --extract bashowl_*.dsc source
cd source && dpkg-buildpackage --no-sign
cp ../bashowl* /out/   # dpkg-buildpackage made the source package again, so take that one too
'''))
print(f'{ARCH}: builds from source in Debian {args.system}, without network, with only what debian/control asks for')

# These two don't need each other, so they run side by side.
look = start(ours('tools'), 'lintian --info --tag-display-limit 0 --fail-on none *.changes')
test = start(ours('user'), 'autopkgtest --user tester *.deb *.dsc -- null', user='0:0')
# Plain images, with nothing that a test needs: what the package forgets to ask for is missing here. This also finds a package that
# only works where it was built.
plain = {system: start(f'{DEBIAN}{system}', '''
cp bashowl_*.deb /tmp/ && cd /tmp
apt-get install -y ./bashowl_*.deb
echo one > a && echo two > b
echo '. /usr/share/bashowl/bashowl.bash' > .bashrc
HOME=/tmp TERM=xterm bash -ic 'bashowl explain "mv a b"' | tee said
grep -q 'overwrites 1 file' said
''', user='0:0') for system in SYSTEMS[SYSTEMS.index(args.system):]}
for system, run in plain.items():
    finish(f'install-{system}', run)
print('installs and shows a preview in a plain Debian:', ', '.join(plain))
said = finish('lintian', look)
found = re.findall(r'^[EW]: .*', said, re.M)
later = [l for l in found if draft and ('initial-upload-closes-no-bugs' in l or 'wrong-bug-number-in-closes #NNNNNN' in l)]  # the number comes with the message to Debian
found = [l for l in found if l not in later]
tested = finish('autopkgtest', test)
print(*re.findall(r'^.* previews exactly right.*', tested, re.M)[:1], sep='\n')
results = re.findall(r'^(previews|typing) +(PASS|FAIL|SKIP)', tested, re.M)
print('its own tests:', ', '.join(f'{name} {result}' for name, result in dict(results).items()))
if {(n, 'PASS') for n in ('previews', 'typing')} - set(results):
    sys.exit('Not every test ran and passed.')
print(f'lintian: errors and warnings: {len(found)}', *found, sep='\n  ')
if later:
    print("  not counted until the changelog says it is released: it doesn't close the bug with the intent to package yet")
sys.exit(bool(found))
