## DESCRIPTION

Copy files between this machine and another one over SSH. SOURCE and
TARGET are local paths or `[USER@]HOST:PATH`; HOST can be a `Host` of
your `~/.ssh/config`, whose `HostName`, `User`, `Port`, `IdentityFile`
and `ProxyJump` apply, as for `ssh` (with no user anywhere, your own
name). Copies go over SFTP, as OpenSSH's scp does today, so the other
machine needs an SFTP server: Linux, macOS (Remote Login) and Lepton's
`sshd` have one.

A remote PATH is relative to your home there; `~` and `~/PATH` mean the
same. Wildcards in the last part of a remote SOURCE are matched on the
other machine (quote them, so this shell leaves them alone): files
starting with `.` only when the pattern does. A space or other
character in a remote PATH is part of the name.

With several SOURCEs, or when TARGET is a directory, the files go into
it under their own names; otherwise TARGET is the new file's name. A new
file gets its source's permissions. Files are written as they arrive, so
a large one needn't fit in memory. Copying between two other machines is
not supported: copy here, then on.

## OPTIONS

- `-r`: copy directories and everything in them.
- `-p`: keep modification and access times (and permissions).
- `-q`: don't show each file as it is copied (shown on a terminal).
- `-P PORT`: connect to PORT.
- `-i KEY`: use this private key (before the configured ones).
- `-J JUMP`: go through this jump host (`[USER@]HOST[:PORT]`).
- `-o OPTION=VALUE`: as in `~/.ssh/config`: `Port`, `User`,
  `IdentityFile`, `StrictHostKeyChecking`, `ProxyJump`, `ProxyCommand`.
- `-C`, `-v`, `-T`, `-3`, `-4`, `-6`, `-A`, `-O`, `-s`, `-l LIMIT`, `-F
  FILE`, `-c CIPHER`: accepted and ignored.

## EXIT STATUS

0 if everything was copied, 1 if something wasn't (or for a usage
error), 255 if the connection couldn't be made.

## EXAMPLES

    scp neo:~/Downloads/touchbar.HEIC ~/Pictures/
    scp 'neo:~/Downloads/*.HEIC' ~/Pictures/
    scp -r ~/notes me@server:backup/
    scp -P 2222 report.pdf me@server.example.com:
    scp -p me@mac.local:Projects/app/README.md .

## SEE ALSO

rsync(1), ssh(1), sshfs(1), sshd(1)
