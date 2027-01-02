## DESCRIPTION

Make a named pipe (a FIFO) of each NAME: a file one program writes to
and another reads from, as if through `|`, though the two needn't be
started together. Writing blocks until something reads, and reading
until something writes.

## OPTIONS

- `-m MODE`, `--mode=MODE`: its permissions (octal or symbolic); 644
  otherwise.

## EXIT STATUS

0 on success, 1 if a NAME could not be made (it exists, say).

## EXAMPLES

    mkfifo /tmp/pipe
    ls -l > /tmp/pipe &
    cat /tmp/pipe

## SEE ALSO

mknod(1), tee(1)
