## DESCRIPTION

Print the PID of every process whose command line contains PATTERN (a
plain string, not a regular expression): Lepton's first, then Linux
processes (programs such as Firefox, daemons) as `kPID`, which `kill`
takes. Never `pgrep` itself, Lepton's virtual machine or kernel
threads.

## EXIT STATUS

0 if a process matched, 1 otherwise.

## EXAMPLES

    pgrep firefox
    pgrep speakersafetyd        # k289

## SEE ALSO

pkill(1), ps(1), kill(1)
