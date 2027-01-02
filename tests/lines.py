"""Silence must mean "this changes nothing". Does every command that isn't harmless show a line?

    python3 tests/lines.py                            asks for the previews
    python3 tests/lines.py --typed                    types each one into a real terminal too (needs pyte)
    python3 tests/lines.py --typed --image bashowl-test:13    the same inside a throwaway container (podman or docker)

The commands are those in src/commands.txt. Nothing is run: a line is typed, read, and cleared again.
"""

import os, re, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

import fakes

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if '--typed' in sys.argv:
    import live  # with --image, this goes on in a container

# "NAME x" is typed for each command. For these, that changes nothing or is an error, so they get a use that does change something.
CHANGES = {
    'builtin': 'builtin eval x', 'chage': 'chage -d 0 x', 'dd': 'dd of=x', 'dmesg': 'dmesg -C', 'find': 'find . -exec x {} +', 'fuser': 'fuser -k x',
    'hostname': 'hostname -F x', 'install': 'install x y', 'journalctl': 'journalctl --rotate', 'ln': 'ln x y', 'mv': 'mv x y', 'cp': 'cp x y', 'nice': 'nice x', 'sed': 'sed -i s/a/b/ x',
    'sdiff': 'sdiff -o x a b', 'shuf': 'shuf -o x x', 'sort': 'sort -o x x', 'sysctl': 'sysctl -w x=1', 'tar': 'tar cf x.tar .', 'timeout': 'timeout 5 x',
    'udevadm': 'udevadm trigger', 'uniq': 'uniq x y', 'wipefs': 'wipefs -a x', 'chmod': 'chmod 600 x', 'chown': 'chown root x', 'chgrp': 'chgrp root x',
    'truncate': 'truncate -s 0 x', 'mknod': 'mknod x p', 'awk': "awk '{print > $1}' x", 'mawk': "mawk '{system($1)}' x", 'nawk': 'nawk -f x',
    'chroot': 'chroot / x',
}  # fmt: skip
# These change nothing, so they must stay silent.
READS = r"""
ls|ls -la|cat x|grep -r x .|cat x && ls|cat x | grep y | wc -l|cd /|echo hi|echo "a; b" 'rm x' \$x|X=5|echo $((1 + 2)) $?|[ -f x ]|command -v rm|type rm|nohup ls > /dev/null|time ls|time -p ls|sudo ls|sudo|env|nohup|!|cat <<EOF|cat <<< hi
sort x|sort -rn -k 2 -t , x|sort -t: -k3,3n /etc/passwd|ls | sort | uniq -c | sort -rn | head|uniq -f 1 x|shuf -n 3 x|awk '{print $1}' x|awk -F: -v a=1 '$3 == a' x|sed s/hello/bye/ x|sed -n 5p x
date|date +%F|date -d tomorrow +%F|date -u|hostname|hostname -I|mount|mount -l|swapon --show|dmesg -T|dmesg -Tw -l err|stty -a|history|history 10|hwclock
ip a|ip -br addr show eth0|ip -c link|ip route get 1.1.1.1|systemctl|systemctl status ssh|systemctl --user list-units --all|systemctl --failed|service ssh status|journalctl -xeu ssh|journalctl -n 50 -f|loginctl|timedatectl|networkctl list
apt list --installed|apt search x|apt show x|apt-mark showhold|dpkg -l|dpkg -S /bin/ls|dpkg --get-selections|dpkg-deb -c x.deb|update-alternatives --display editor|crontab -l|crontab -u x -l|sysctl -a|sysctl kernel.pid_max
fdisk -l|fdisk -l /dev/sda|parted -l|sfdisk -d /dev/sda|tune2fs -l /dev/sda1|wipefs /dev/sda|fuser -v x|chage -l x|passwd -S|ssh-add -l|nft list ruleset|iptables -L -n -v|iptables -t nat -nvL --line-numbers|ufw status verbose|kmod list|udevadm info -a -n /dev/sda
docker ps -a|docker logs -f x|docker image ls|docker compose ps|podman inspect x|pip list|npm ls|python3 --version|bash --version|git --help
git|git status|git log --oneline -5|git diff HEAD|git show|git grep -n x|git branch|git branch -a|git branch --list x|git remote -v|git tag|git config user.name|git stash list|git -C .. status|git --no-pager diff
nice ls|timeout 5 cat x|watch ls|xargs grep x|ls | xargs -n 1 wc -l|find . -name x|find . -type f | xargs cat
"""
# And these look like them, but are not.
LINES = r"""
aws s3 ls|sudo aws|sl x|./ls|../mv a b|~/bin/x|cat x; aws|aws && ls|ls | aws|ls &aws|bash|sudo bash|curl x | bash|cat x | sudo sh -s y|bash <<EOF|python3 < x|bash -c 'aws'|bash -lc aws|python3 -c aws|perl -pi -e s/a/b/ x
echo $((1 + 2)) > x|echo $((1+2)); aws|echo $(aws)|echo "$(aws)"|ls `aws`|cat <(aws)|X=$(aws)|X="$(aws)" ls|echo ${x:-$(aws)}|echo $((x[$(aws)]))|ls > >(aws)|cat <<< $(aws)|eval aws|source x|. ./x|exec aws|builtin eval x|coproc aws|for i in 1; do aws; done|(aws)|{ aws; }|aws() { ls; }|ls <> x
sort -ro x x|sort -k 2 -o x x|sort --output=x x|sort --outp x x|sort --compress-program=x x|uniq x y|uniq -f 1 x y|shuf -ox x|awk '{print | $1}' x|awk -i inplace 1 x|sed 's/a/b/w y' x|sed -n '1e aws' x|find . -exec aws {} +
date -s 10:00|date 01010000|date -d tomorrow -s x|hostname x|mount -a|mount /dev/sda1 /mnt|swapon -a|dmesg -c|dmesg -lc -C|history -c|stty -echo|hwclock -w|less -ox x|less --log-file=x x|file -C|ss -tK|jobs -x aws
ip link set eth0 down|ip route add x|ip -b x|ip netns exec x aws|systemctl stop ssh|systemctl --now disable x|systemctl --user restart x|service ssh stop|journalctl --vacuum-size=1M|journalctl -n --rotate|journalctl -b --flush|timedatectl set-time x
apt install x|apt list -o x=y|apt-mark hold x|dpkg -i x.deb|dpkg -r x|update-alternatives --set x y|crontab -r|crontab x|sysctl -p|sysctl x=1|fdisk /dev/sda|parted /dev/sda|wipefs -a x|fuser -vk x|passwd|ssh-add -D|nft flush ruleset|iptables -F|iptables -L -Z|ufw disable|udevadm info --cleanup-db
docker run x|docker rm x|docker compose up|podman system prune|pip install x|npm install|npm|make|reboot|python3|vim x|ssh x aws|ssh x|su|su -c aws
git push|git push --force|git stash|git stash drop|git checkout main|git reset x|git branch x|git branch -m x|git remote add x y|git remote -v update|git tag v1|git config x y|git config --unset x|git log --output=x|git grep -O x|git -C .. push|git -c x=y status
nice aws|nice -n 5 aws|timeout 5 aws|watch 'ls; aws'|watch aws|xargs aws|ls | xargs -0 aws|xargs --max-args 1 aws|nohup ls|nohup aws|time aws|command aws|env X=1 aws
"""
PARTS = 8  # so many at the same time
ASK = 'enable -f "$0/bashowl.so" bashowl && bashowl on "$0/engine.bash" || exit; for _line; do bashowl explain "$_line"; echo ==; done'


def uses():
    """Pairs: a line, and whether it must show something."""
    for l in open(ROOT + '/src/commands.txt'):
        if l.strip() and not re.match('# |#$', l):
            name, kind = l.split()[:2]
            if kind != '4':
                yield CHANGES.get(name, name + ' x'), True
            elif name not in ('cd', 'builtin'):  # "cd x" says that there is no folder x
                yield name + ' x', False
    if '--typed' not in sys.argv:
        yield 'ls\naws', True  # Enter would end the line in a terminal
        yield 'echo "a\nb" x', False
    for text, want in (READS, False), (LINES, True):
        for l in text.strip().splitlines():
            for c in re.split(r'(?<! )\|(?! )', l):  # a pipe has spaces around it, and | between two lines has none
                yield c, want


def explain(lines, folder):
    run = subprocess.run(['bash', '--norc', '-c', ASK, ROOT + '/src', *lines], cwd=folder, env=dict(PATH=f'{AT}/fakes:' + os.environ['PATH'], LANG='C.UTF-8', HOME='/home/you'), capture_output=True, text=True)
    return [r.strip() for r in run.stdout.split('==\n')[:-1]]


def typed(pairs, folder):
    """The same in a real terminal. What is there after a moment is what a person sees."""
    t, wrong = live.T(folder, ps1='$ ', cols=150), []
    below = lambda: [l for l in t.lines()[1:] if l]
    for c, want in pairs:
        t.send(c + ' ' * want)  # without the space, a last word that is no command yet may still grow. tests/live.py checks that
        t.pump(0.01)
        if want:
            t.wait(lambda _: below() and below()[0].startswith('  '), 4)
        else:
            t.pump(0.12)
        seen = below()
        if bool(seen) != want or not t.lines()[0].startswith('$ ' + c[:20].rstrip()):
            wrong.append((c, seen))
        t.send('\x05\x15')
        t.wait(lambda x: x.strip() == '$', 2)
    t.close()
    return wrong


AT = tempfile.mkdtemp(prefix='bashowl-fakes-')
fakes.make(AT)
with tempfile.TemporaryDirectory(prefix='bashowl-lines-') as folder:
    pairs = list(uses())
    with ThreadPoolExecutor(PARTS) as pool:
        if '--typed' in sys.argv:
            live.own()  # makes the home folder once, before the threads would all make one
            wrong = sum(pool.map(lambda i: typed(pairs[i::PARTS], folder), range(PARTS)), [])
        else:
            shown = sum(pool.map(lambda i: list(zip(pairs[i::PARTS], explain([c for c, _ in pairs[i::PARTS]], folder))), range(PARTS)), [])
            wrong = [(c, rows) for (c, want), rows in shown if bool(rows) != want or 'went wrong' in rows]
            assert len(shown) == len(pairs), 'the previews stopped early'
    assert not os.listdir(folder), 'something was made'
need = sum(w for _, w in pairs)
print(f'{live.system("") + ", typed: " if "--typed" in sys.argv else ""}{need} lines that may change something and {len(pairs) - need} that only read, {len(wrong)} not as they should be')
calls = fakes.called(AT)
shutil.rmtree(AT)
for c in calls:
    print('  THE PREVIEW RAN', c)
for c, rows in wrong:
    print('  WRONG', c, '|', rows or 'shows nothing')
sys.exit(bool(wrong or calls))
