## DESCRIPTION

Make a special file NAME: a block device (`b`), a character device (`c`
or `u`), with the MAJOR and MINOR device numbers the kernel knows it by,
or a named pipe (`p`, as mkfifo(1)). Devices are usually made by the
kernel in /dev already; this is for the rare one that isn't. Only root
may run it.

## OPTIONS

- `-m MODE`, `--mode=MODE`: its permissions; 644 otherwise.

## EXIT STATUS

0 on success, 1 if NAME could not be made.

## EXAMPLES

    sudo mknod /dev/loop9 b 7 9
    sudo mknod pipe p

## SEE ALSO

mkfifo(1), lsblk(1)
