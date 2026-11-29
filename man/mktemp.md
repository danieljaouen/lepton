## DESCRIPTION

Make a temporary file, or a folder with `-d`, with a name nothing else
has, and print its path. It's yours, and only you can read it (mode
600; a folder 700). Scripts use it for scratch files, and remove them
with a `trap`:

    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT

Without TEMPLATE the name is `tmp.` and ten random letters and digits,
in `$TMPDIR` (else `/tmp`). A TEMPLATE's trailing `X`s (at least three)
are replaced by random characters: `report.XXXX` gives `report.a8Kq`.
A TEMPLATE with a `/` in it is a path, relative to the current folder.

## OPTIONS

- `-d`, `--directory`: a folder rather than a file.
- `-p DIR`, `--tmpdir DIR`: in DIR.

## EXAMPLES

    mktemp
    mktemp -d
    mktemp -p ~/scratch notes.XXXXXX
    work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

## SEE ALSO

builtins(1), https://trylepton.app/docs/scripting.html
