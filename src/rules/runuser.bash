# runuser: what su does, for root alone, and with -u a command without a shell
# kind: 5
# options: -l, -u root
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ runuser -u root rm a.log
#   only root may use runuser
#   $ runuser -c 'rm a.log'
#   only root may use runuser

_owl_runuser() { _owl_load su && _owl_su; }
