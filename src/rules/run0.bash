# run0: asks systemd to run a command as root, or as another user
# kind: 5
# options: --background=41, --description=x, --help, --nice=5, --no-ask-password, --pipe, --pty, --setenv=x=1, --unit=x, --user=root, -u root, -D ., --chdir=., --version
# declined: -g root, --group=root, --property=x=1, --machine=x, -i, --via-shell
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ run0 mkdir /new-folder
#   creates 1 folder: /new-folder
#   $ run0 rm a.log
#   deletes 1 file (10 B): a.log
#   $ run0 -D old rm a.log
#   deletes 1 file (2 B): old/a.log
#   run0 runs this in old
#   $ run0 --chdir=old bash -c 'rm a.log; mkdir new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 folder: old/new
#   run0 runs this in old
#   each part is judged on your files as they are now
#   $ run0 -u nosuchuser rm a.log
#   there is no user nosuchuser
#   $ run0
#   opens a shell as root, and what you type in there decides what changes
#   $ run0 cat a.log
#   $ run0 rm nofile
#   nofile does not exist
#   $ run0 -g root rm a.log
#   no preview: an option of run0 here is not covered yet
#   $ run0 rm a.log > /etc/new
#   you may not write to /etc/new, and run0 does not cover the > part, so rm will not run

_owl_run0() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  type -P run0 >/dev/null || { _owl_fails "there is no run0 on this computer"; _owl_ended; return; }
  _owl_lead +D:u:g:hViMkKv 'user/u: group/g: chdir/D: unit/n: description/n: nice/n: setenv/E: background/n: no-ask-password/n pty/n pipe/n pty-late/n help/h version/V property/x: slice/n: slice-inherit/n machine/M:
    via-shell/i shell-prompt-prefix/n: lightweight/n: area/M: empower/M reset-timestamp/k remove-timestamp/K validate/v' || { _owl_ended; return; }
  [[ $opts == *[hV]* ]] && { ended=ok rest=(); return 0; }
  w=${opts//[!giMxkKv]/}; [[ $w ]] && { why="an option of run0 here is not covered yet"; return 1; }
  [[ $opts == *E* ]] && fresh=2; user=${val[u]-root}; _owl_user "$user" || { _owl_ended; return; }; [[ $uid != 0 ]] && goes=home; [[ $opts == *D* ]] && goes=${val[D]}
  return 0
}
