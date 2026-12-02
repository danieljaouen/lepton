## DESCRIPTION

Run Elixir code: the expression CODE given with `-e`, or the script
FILE.exs. ARGS are available as `System.argv()`.

For users other than root, it runs as on any other system: in an Erlang
VM of its own, started as you, so it can do what you can and nothing
more (writing `/etc`, say, is refused). Run by root, it runs inside
Lepton's own VM, with Lepton's modules at hand (and the variables `args`
and `ctx`): that's administering the system.

An executable `*.exs` file can also be run by name, like any command.

In a pipe, your code reads its input (`IO.gets/1`, `IO.stream/2`) as it
comes, so `tail -f log | elixir filter.exs` works line by line, and an
input that's never closed doesn't keep the code from starting.

## OPTIONS

- `-e CODE`: evaluate CODE.
- `-v`: print the Elixir and Erlang/OTP versions.

## EXIT STATUS

0 on success, 1 if the code raised an error (which is printed); as you,
the status `System.halt/1` gives.

## EXAMPLES

    elixir -e 'IO.puts(Enum.sum(1..100))'
    elixir script.exs one two

## SEE ALSO

iex(1), mix(1), erl(1)
