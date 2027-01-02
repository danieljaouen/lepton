## DESCRIPTION

Follow each PATH one component at a time, as util-linux's `namei`
does, and print a line for each: the folders on the way, the file at
the end, and every symbolic link with where it points. A link's target
is followed in turn, its components indented under it, so you can see
where a path really leads, and which part of it is missing or
unreadable.

Each line starts with the component's type:

- `d`: a folder (`D` for a mount point, with `-x`)
- `l`: a symbolic link
- `-`: a regular file
- `c`, `b`: a character or block device
- `p`, `s`: a FIFO or a socket

A component that isn't there ends the path with `NAME - No such file or
directory`. Something that isn't a folder, with more of the path after
it, ends it with `Not a directory`.

## OPTIONS

- `-m`, `--modes`: show each component's permissions (`drwxr-xr-x`)
  where its type would be.
- `-o`, `--owners`: show each component's owner and group.
- `-l`, `--long`: `-m -o -v` together.
- `-v`, `--vertical`: line the types (or modes) up in one column, and
  indent the names after them.
- `-n`, `--nosymlinks`: show a link at the end of the path without
  following it. Links on the way are still followed.
- `-x`, `--mountpoints`: mark mount points with `D`.

## EXIT STATUS

0 if every PATH could be followed to its end; 1 if one couldn't (a
missing component, too many levels of links), or no PATH was given.

## EXAMPLES

    namei /usr/bin/vi
    namei -l ~/.config/nvim/init.lua
    namei -x /media/USB/photos
    namei -n ~/current

## SEE ALSO

readlink(1), realpath(1), ls(1), stat(1)
