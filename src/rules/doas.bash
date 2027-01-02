# doas: runs a command as root, or as another user
# kind: 5
# options: -L, -n, -s, -u root, -C /etc/doas.conf
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ doas mkdir /new-folder
#   creates 1 folder: /new-folder
#   $ doas rm a.log
#   deletes 1 file (10 B): a.log
#   $ doas -u nosuchuser rm a.log
#   there is no user nosuchuser
#   $ doas -s
#   opens a shell as root, and what you type in there decides what changes
#   $ doas sh -c 'rm *.log'
#   deletes 2 files (21 B): a.log  b.log
#   $ doas bash -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ doas rm -z a.log
#   rm stops with an error: it does not know -z
#   $ doas nofile
#   bashowl doesn't know nofile, so it can't say what this does
#   $ doas
#   $ doas cat a.log

_owl_doas() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  _owl_lead +C:Lnsu: '' || { _owl_ended; return; }
  [[ $opts == *[CL]* ]] && { ended=unknown rest=(); return 0; }
  [[ $opts == *s* ]] && rest=(); user=${val[u]-root}
  return 0
}
