Stdin temp file cleanup:
  $ echo "abcd" | docfd --cache-dir .cache --search "a" | tail -n +2
  1: abcd
     ^^^^
  $ ls /tmp/docfd-*
  ls: cannot access '/tmp/docfd-*': No such file or directory
  [2]

Stdin and path both specified:
  $ echo "0123" | docfd --cache-dir .cache abcd.txt --search "01" # Should not print anything since stdin should be ignored.
  [1]
  $ echo "0123" | docfd --cache-dir .cache abcd.txt --search "ab"
  $TESTCASE_ROOT/abcd.txt
  1: abcd
     ^^^^

--underline:
  $ docfd --cache-dir .cache --underline never abcd.txt --search "ab|cd"
  $TESTCASE_ROOT/abcd.txt
  1: abcd
  
  1: abcd
  $ docfd --cache-dir .cache --underline always abcd.txt --search "ab|cd"
  $TESTCASE_ROOT/abcd.txt
  1: abcd
     ^^^^
  
  1: abcd
     ^^^^
  $ docfd --cache-dir .cache --underline auto abcd.txt --search "ab|cd"
  $TESTCASE_ROOT/abcd.txt
  1: abcd
     ^^^^
  
  1: abcd
     ^^^^

--color:
  $ docfd --cache-dir .cache --color never abcd.txt --search "ab|cd"
  $TESTCASE_ROOT/abcd.txt
  1: abcd
     ^^^^
  
  1: abcd
     ^^^^
  $ # The output below is messed up after passing through Dune, I do not know why.
  $ docfd --cache-dir .cache --color always abcd.txt --search "ab|cd"
  $TESTCASE_ROOT/abcd.txtE1: abcdE   ^^^^E
  1: abcdE   ^^^^E
  $ docfd --cache-dir .cache --color auto abcd.txt --search "ab|cd"
  $TESTCASE_ROOT/abcd.txt
  1: abcd
     ^^^^
  
  1: abcd
     ^^^^

--list-indexed-words:
  $ docfd --cache-dir .cache-words --list-indexed-words abcd.txt
  1 abcd
  $ docfd --cache-dir .cache-words2 --list-indexed-words words.txt
  3 b
  1 a
  $ docfd --cache-dir .cache-shared --index-only abcd.txt > /dev/null 2>&1
  $ docfd --cache-dir .cache-shared --list-indexed-words words.txt
  3 b
  1 a

--list-indexed-words (unicode whitespace token ignored):
  $ printf 'a\302\240a\n' > nbsp.txt
  $ docfd --cache-dir .cache-nbsp --list-indexed-words nbsp.txt
  2 a

--list-indexed-words (many files):
  $ mkdir many
  $ i=1; while [ $i -le 1001 ]; do echo word > many/f$i.txt; i=$((i+1)); done
  $ docfd --cache-dir .cache-many --list-indexed-words many
  1001 word
