## DESCRIPTION

Copy files and set their mode, as a Makefile's install step does: with
two names, SOURCE is copied to DEST; with a folder last (or `-t DIR`),
each SOURCE into it. An existing DEST is replaced, not written through.
Copies get mode 755 unless `-m` says. With `-d`, make the folders named
(and their parents) instead.

## OPTIONS

- `-m MODE`, `--mode=MODE`: the mode, octal or symbolic (chmod(1)).
- `-d`, `--directory`: make folders.
- `-D`: make DEST's missing parent folders first.
- `-t DIR`, `--target-directory=DIR`: copy into DIR.
- `-T`, `--no-target-directory`: DEST is a file, even if a folder has its
  name.
- `-o OWNER`, `--owner=OWNER`, `-g GROUP`, `--group=GROUP`: set the
  owner and group (root only).
- `-p`, `--preserve-timestamps`: keep SOURCE's modification time.
- `-C`, `--compare`: leave DEST alone when it is the same already.
- `-v`, `--verbose`: say each copy.
- `-s`, `--strip`, `-c`: accepted; Lepton has no strip, so binaries are
  copied as they are.

## EXIT STATUS

0 on success, 1 if something could not be copied or made.

## EXAMPLES

    install -m 755 myscript ~/bin/myscript
    install -D -m 644 app.conf ~/.config/app/app.conf
    install -d ~/projects/new/src

## SEE ALSO

cp(1), chmod(1), mkdir(1)
