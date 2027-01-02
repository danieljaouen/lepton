## DESCRIPTION

Run COMMAND so that it goes on when you log out or close the terminal
(a hangup), usually in the background: `nohup COMMAND &`. If its output
would go to the terminal, it is appended to `nohup.out` (in the current
folder, or your home if that can't be written), and errors go there
too; input from the terminal is replaced by nothing.

## EXIT STATUS

COMMAND's status; 125 if nohup itself failed, 127 if COMMAND wasn't
found.

## EXAMPLES

    nohup ./long-job.sh &
    nohup rsync -a ~/Photos server:photos > sync.log 2>&1 &

## SEE ALSO

nice(1), timeout(1), tmux(1)
