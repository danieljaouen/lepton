## DESCRIPTION

Page through gzip files with less(1), decompressed as they're read
(`zcat -f FILE... | less`). A file that isn't gzip is shown as it is.

## EXAMPLES

    zless access.log.gz
    zless notes.txt.gz notes.txt

## SEE ALSO

less(1), zcat(1), zgrep(1)
