# sh: the same as bash -c, but it knows less than bash. What the two may read in another way gets no preview
# kind: 5
# options: -e, -i, -u, -v, -x
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ sh -c 'rm a.log'
#   deletes 1 file (10 B): a.log
#   $ sh -c 'cd old; rm a.log; touch new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ sh -c "rm -rf $nothing/"
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ sh -c 'rm {a,b}.log'
#   no preview: sh may read this in another way than bash
#   $ sh -c 'x=a.log; rm $x'
#   no preview: an earlier part of this line sets a variable first
#   $ sh -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ sh -c 'aws s3 rm x'
#   bashowl doesn't know aws, so it can't say what this does
#   $ sh -c 'cat a.log' > new
#   creates 1 file: new
#   $ sh -c 'cat a.log'
#   $ sh -ec 'rm a.log; rm b.log'
#   runs this code: rm a.log; rm b.log
#   $ sh old/a.log
#   runs old/a.log, and bashowl can't look inside
#   $ sh
#   opens sh, and what you type in there decides what changes

_owl_sh() { _owl_load bash && _owl_bash "$@"; }
