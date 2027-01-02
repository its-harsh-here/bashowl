# pkexec: runs a command as root, or as another user, in that user's home folder
# kind: 5
# options: --disable-internal-agent, --help, --user root, --version
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ pkexec mkdir /new-folder
#   creates 1 folder: /new-folder
#   pkexec runs this in /root
#   $ pkexec rm a.log
#   no preview: pkexec runs this in /root, and you may not look in there
#   $ pkexec rm -r old
#   no preview: pkexec runs this in /root, and you may not look in there
#   $ pkexec bash -c 'mkdir /new-folder'
#   creates 1 folder: /new-folder
#   pkexec runs this in /root
#   $ pkexec bash -c 'mkdir new'
#   no preview: pkexec runs this in /root, and you may not look in there
#   $ pkexec --user nosuchuser rm a.log
#   there is no user nosuchuser
#   $ pkexec
#   opens a shell as root, and what you type in there decides what changes
#   $ pkexec export x=1
#   pkexec runs this in /root
#   export is built into bash, so pkexec cannot run it
#   $ pkexec apt install x
#   no preview for apt yet
#   pkexec runs this in /root
#   $ pkexec cat a.log
#   pkexec runs this in /root

_owl_pkexec() {
  [[ ! $rule ]] || { _owl_blind "no preview for $cmd written like this yet"; last=unknown; return; }
  _owl_lead +u: 'version/V help/H disable-internal-agent/d keep-cwd/k user/u:' || { _owl_ended; return; }
  [[ $opts == *[VH]* ]] && { ended=ok rest=(); return 0; }
  if [[ $opts == *k* ]] && ! command grep -qs keep-cwd -- "$(type -P pkexec)"; then _owl_fails "pkexec here is too old for --keep-cwd"; _owl_ended; return; fi
  user=${val[u]-root}; [[ $opts == *k* ]] || goes=home
  return 0
}
