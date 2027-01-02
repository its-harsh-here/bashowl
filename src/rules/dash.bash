# dash: the same as bash -c, but it knows less than bash. What the two may read in another way gets no preview
# kind: 5
# options: -e, -i, -u, -v, -x
# declined: none
# folder: echo 'GET / 200' > a.log; echo 'GET /x 404' > b.log; mkdir old; echo x > old/a.log
# examples:
#   $ dash -c 'rm a.log'
#   deletes 1 file (10 B): a.log
#   $ dash -c 'cd old; rm a.log; touch new'
#   deletes 1 file (2 B): old/a.log
#   creates 1 file: old/new
#   each part is judged on your files as they are now
#   $ dash -c "rm -rf $nothing/"
#   $nothing is empty here
#   this is your entire system
#   rm refuses to delete / itself
#   $ dash -c 'rm {a,b}.log'
#   no preview: sh may read this in another way than bash
#   $ dash -c 'x=a.log; rm $x'
#   no preview: an earlier part of this line sets a variable first
#   $ dash -c 'rm $1' x a.log
#   no preview: $1 is only known once it runs
#   $ dash -c 'aws s3 rm x'
#   bashowl doesn't know aws, so it can't say what this does
#   $ dash -c 'cat a.log' > new
#   creates 1 file: new
#   $ dash -c 'cat a.log'
#   $ dash -ec 'rm a.log; rm b.log'
#   runs this code: rm a.log; rm b.log
#   $ dash old/a.log
#   runs old/a.log, and bashowl can't look inside
#   $ dash
#   opens dash, and what you type in there decides what changes

_owl_dash() { _owl_load bash && _owl_bash "$@"; }
