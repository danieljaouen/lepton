## DESCRIPTION

List open files: for each process with a file open, its program
(COMMAND), PID, user, descriptor (FD), and the file. Lepton's programs
are listed by their PIDs, as `ps` shows them; Linux processes (Firefox,
daemons) by `kPID`, as `ps -e` shows them. Either is what `kill` takes.

Lepton's programs all run inside one Linux process, the Erlang virtual
machine, so a Linux lsof sees one program, `beam.smp`, holding all their
files. This one traces each of the virtual machine's descriptors to the
Lepton program that holds it: one it started (a server, a task) counts
as its own, and Lepton's own servers as PID 1, `init`. The descriptors
none holds (the machine's own pipes and event queues) are listed as the
virtual machine's, `beam.smp`, by its Linux PID.

With no FILE and no option, everything open is listed. FILE selects
the processes that have that file open (the same file under any name:
by device and inode); a mount point (such as `/media/sdb1`) selects
everything open on its file system. A file shows only while it is open:
most programs, `le` among them, read a file and close it, and open it
again only to save it.

Without root, only your own processes are listed. As root (`sudo
lsof`), everyone's.

The columns: COMMAND; PID; USER; FD, the descriptor's number and mode
(`r` read, `w` write, `u` both), or `cwd` (working directory) and `txt`
(program file) for a Linux process; TYPE (`REG` file, `DIR`, `CHR`
character device, `BLK` block device, `FIFO` pipe, `IPv4`/`IPv6`
socket, `unix` socket, `a_inode` kernel object); DEVICE (major,minor);
SIZE/OFF (a file's size, or `0tN`, a device's or pipe's offset); NODE
(inode, or `TCP`/`UDP`); NAME (the path, or a socket's addresses and
TCP state).

Selections (FILE, `+D`, `+d`, `-i`, `-p`, `-u`, `-c`) are ORed: a file
is listed when any selects it. With `-a`, all must.

## OPTIONS

- `-a`: AND the selections instead.
- `-c NAME`: processes whose program name starts with NAME.
- `-i [46][PROTO][@HOST][:PORT]`: network sockets: all of them, or
  those of IPv4 or IPv6, `tcp` or `udp`, with HOST or PORT (a number,
  or a service name such as `ssh`) at either end: `-i :22`, `-i tcp`,
  `-i 4tcp@127.0.0.1:8080`.
- `-p PID,...`: those processes (`412`, `k8811`).
- `-u USER,...`: those users' processes.
- `+D DIR`: files under DIR, at any depth.
- `+d DIR`: files directly in DIR.
- `-t`: only the PIDs, one per line, for `kill $(lsof -t FILE)`.
- `-n`, `-P`, `-l`, `-w`: accepted, and change nothing: addresses,
  ports and users are always shown as numbers and names as they are,
  and there are no warnings.

Any other option is handed to the lsof of the `lsof` package when it
is installed (`sudo app install lsof`), which sees Linux processes only.

## EXIT STATUS

0 if something was listed, 1 if nothing was (no process has the file
open), or a FILE doesn't exist, or an option is wrong.

## EXAMPLES

    lsof ~/log.txt
    lsof -i :22
    sudo lsof -i tcp
    sudo lsof +D /media/sdb1
    lsof -c tail
    lsof -p 412
    kill $(lsof -t ~/log.txt)

## SEE ALSO

ps(1), kill(1), umount(1), ss(1), https://trylepton.app/docs/system.html#open-files-lsof
