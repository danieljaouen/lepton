## DESCRIPTION

On an installed system `/etc` is the release's, with your changes over
it: a file you edit or add there is kept across restarts, a file you
delete stays deleted, and the files you never touched are the
release's, updated with each release (an overlay file system, the
changes kept on the data partition in `/persist/etc`). The files Lepton
writes at every boot (`passwd`, `group`, `resolv.conf`, `localtime`,
`timezone`) are written again then, and left out here.

`etc` says whether that's so, and how many files differ from the
release's. On the live ISO `/etc` is in memory, and resets at boot.

## COMMANDS

- `etc`, `etc status`: whether your changes to `/etc` are kept, and how
  many files differ.
- `etc diff`: the files that differ: `M` changed, `A` added, `D`
  deleted.
- `etc diff FILE`: how FILE differs from the release's (unified diff).
- `etc reset FILE...`: put FILE back as the release has it (a file the
  release doesn't have is removed). Takes `sudo`.

## EXAMPLES

    etc
    etc diff
    etc diff ssh/sshd_config
    sudo etc reset hosts

## SEE ALSO

app(1), mount(1), https://trylepton.app/docs/system.html#storage-and-persistence
