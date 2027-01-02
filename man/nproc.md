## DESCRIPTION

Print the number of processors available: as many cores as Lepton may
use, or `OMP_NUM_THREADS` when it is set (capped by `OMP_THREAD_LIMIT`),
as GNU's nproc does, so a build can run as many jobs (`make -j$(nproc)`).

## OPTIONS

- `--all`: every processor the machine has.
- `--ignore=N`: N fewer (never less than 1).

## EXAMPLES

    nproc
    make -j$(nproc)

## SEE ALSO

arch(1), top(1), free(1)
