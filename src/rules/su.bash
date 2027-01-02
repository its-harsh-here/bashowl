# su: opens a shell as root, or as another user, and with -c runs a command in it
# kind: 5
# options: -, -l, --login, -P, -T, --pty, --no-pty, -s /bin/bash, --shell=/bin/bash, --help, --version
# declined: -f, -g root, -G root, -m, -p, -w x, --fast, --group=root, --supp-group=root, --preserve-environment, --whitelist-environment=x
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ su -c 'mkdir /new-folder'
#   creates 1 folder: /new-folder
#   $ su -c 'rm a.log && rm b.log'
#   deletes 2 files (21 B): a.log  b.log
#   each part is judged on your files as they are now
#   $ su root -c 'rm old/*'
#   deletes 1 file (2 B): old/a.log
#   $ su - -c 'rm a.log'
#   no preview: su runs this in /root, and you may not look in there
#   $ su -c 'echo hi > /etc/new'
#   creates 1 file: /etc/new
#   $ su nosuchuser -c 'rm a.log'
#   there is no user nosuchuser
#   $ su
#   opens a shell as root, and what you type in there decides what changes
#   $ su root script
#   runs script as root, and bashowl can't look inside
#   $ su -c 'cat a.log'
#   $ su rm a.log
#   there is no user rm

_owl_su() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  [[ $name == runuser ]] && (( me )) && { _owl_fails "only root may use runuser"; _owl_ended; return; }
  w=c:fg:G:lmpPTs:w:hV; [[ $name == runuser ]] && w+=u:
  _owl_all "${rest[@]}" && _owl_options "$w" 'command/c: session-command/c: fast/f group/g: supp-group/G: login/l preserve-environment/p pty/P no-pty/T shell/s: whitelist-environment/w: user/u:' "${reply[@]}" || { _owl_ended; return; }
  [[ $opts == *[hV]* ]] && { ended=ok rest=(); return 0; }
  w=${opts//[!mpgGwfu]/}; [[ $w ]] && { why="$name -${w:0:1} is not covered yet"; return 1; }
  fresh=; [[ $opts == *l* ]] && goes=home; [[ ${args[0]} == - ]] && { goes=home; args=("${args[@]:1}"); }; [[ $goes ]] && fresh=1
  user=${args[0]-root}; _owl_user "$user" || { _owl_ended; return; }
  if [[ $opts == *s* ]]; then                                          # only root may choose another shell for a user who has a restricted one
    w=; (( me )) && { w=1; while read -r via; do [[ $via == "$shell" ]] && w=; done; } </etc/shells; [[ $w ]] || shell=${val[s]}
  fi
  if [[ ${shell##*/} == @(nologin|false) ]]; then _owl_fails "$login has no shell, so $name will refuse"; _owl_ended; return; fi
  if [[ $opts != *c* ]]; then
    (( ${#args[@]} > 1 )) || { _owl_ended "opens a shell as $login, and what you type in there decides what changes"; return; }
    _owl_ended "runs ${args[1]:0:50} as $login, and bashowl can't look inside"; return
  fi
  (( me )) && lean=1                                                     # Linux takes TMPDIR away from a program that gets root's rights this way
  rest=() code=${val[c]}; [[ $code ]] || { ended=ok; return 0; }; via=su
  return 0
}
