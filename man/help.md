## DESCRIPTION

With no argument, list every command with a one-line summary, then the
shell's builtin commands. With COMMAND, print that command's summary and
synopsis.

`COMMAND --help` prints the same, and doesn't run the command:
`httpd --help` doesn't start a server. Commands that run another
program pass `--help` on to it (`elixir`, `mix`, `magick`, `docker`,
`psql`), as do those with a help of their own (`fzf`, `vm`) and those
for which it is just text (`echo --help` prints `--help`).

For a command's full manual, use `man COMMAND`. The guides are at
https://trylepton.app/docs/.

## SEE ALSO

man(1), lepton-tutorial(1), keys(1)
