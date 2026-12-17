## DESCRIPTION

End (send TERM to) every process whose command line contains PATTERN
(a plain string), except init and `pkill` itself: Lepton's that you
may signal (your own, those on your terminal, or any as root), and the
Linux processes (programs, daemons) you may signal, your own, or any as
root, never Lepton's virtual machine or kernel threads.

PATTERN is looked for in whole command lines, including programs that
merely mention it in their arguments: make it specific.

## EXIT STATUS

0 if a process matched, 1 otherwise.

## EXAMPLES

    pkill top
    pkill 'sleep 60'

## SEE ALSO

pgrep(1), kill(1), ps(1)
