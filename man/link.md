## DESCRIPTION

Make FILE2 a hard link to FILE1: a second name for the same file, with
no options and nothing else (ln(1) does more). Both names must be on the
same file system, and FILE1 may not be a folder.

## EXIT STATUS

0 on success, 1 if the link could not be made.

## EXAMPLES

    link notes.txt notes-also.txt

## SEE ALSO

ln(1), unlink(1)
