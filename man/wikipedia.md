## DESCRIPTION

Read Wikipedia without the internet. `wikipedia` looks for ZIM files
(Kiwix's: a whole site in one file) on the mounted drives and in their
folders, and in your home folder, `~/Downloads`, `~/Documents`,
`~/Wikipedia` and `~/zim`; has Kiwix serve them, as you, to this
computer only; and opens them in Firefox: the one, or a list of them
all. It's the Start menu's Wikipedia.

Without a desktop it prints the address, and how to read it with
www(1). With no file, it says how to download one. It offers to install
the `kiwix-tools` app if it isn't.

Kiwix goes on until `wikipedia stop`, power-off, or a drive it reads is
ejected (eject(1) stops it first) or pulled out.

## COMMANDS

- `wikipedia`, `wikipedia open`: find the files and open them.
- `wikipedia list`: the files found, their sizes, and which aren't
  complete (those aren't opened).
- `wikipedia stop`: stop serving them.

## EXIT STATUS

0 on success; 1 if no complete file was found, or Kiwix or Firefox
couldn't start; 2 for a wrong command.

## EXAMPLES

    cd /media/BACKUP; wget -c https://download.kiwix.org/zim/wikipedia/wikipedia_en_top_maxi_2026-12.zim
    wikipedia
    wikipedia list

## SEE ALSO

wget(1), firefox(1), www(1), eject(1), app(1), https://trylepton.app/docs/wikipedia.html
