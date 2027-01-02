## DESCRIPTION

Read pairs of words from FILE (or standard input), each pair `A B`
meaning that A comes before B, and print every word once, in an order
where each comes before the words it is paired with: a topological
sort, as for the order to build things that depend on each other. A
word paired with itself only says it exists.

When the pairs make a loop (A before B before A), tsort names the words
in it, breaks it, and goes on; it then exits with 1.

## EXIT STATUS

0 on success; 1 if the input has a loop, an odd number of words, or
could not be read.

## EXAMPLES

    printf 'shoes socks\ntrousers shoes\n' | tsort
    tsort deps.txt

## SEE ALSO

sort(1)
