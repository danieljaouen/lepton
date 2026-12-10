defmodule Lepton.UserVM do
  @moduledoc """
  `elixir`, `iex` and Elixir scripts (`.exs`), run in an Erlang VM of
  their own, as the user who runs them.

  Lepton's VM is the OS, running as root: code evaluated in it can do
  anything, whoever typed it. So for everyone but root, Elixir runs as
  it does on any other system: the Erlang runtime the image boots from
  (`erlexec`, the `start_clean` boot script, the image's Elixir), started
  as the user through `Lepton.RunAs` (as `Lepton.MixVM` does for `mix`),
  with Elixir's own command line (`elixir -e`, `elixir FILE.exs`, `iex`,
  which loads `~/.iex.exs` as that user, and `iex -S mix`, with the
  image's Mix). The packages lpm installed are on its code path, as they
  are in Lepton's VM. On a terminal it gets one of
  its own (`Lepton.Apps.Terminal`), so IEx's line editing works; in a
  pipe it reads and writes as any command.

  Root keeps Lepton's own `elixir` and `iex`, in the OS's VM, with
  Lepton's modules at hand: that's administering the system, and root may.
  """

  @root "/usr/lib/erlang"

  @doc "Should Elixir for `ctx` run in a VM of its own (anyone but root, on Lepton itself)?"
  def separate?(ctx), do: ctx.user not in [nil, "root"] and Lepton.Sys.native?()

  @doc """
  The program and arguments for `mode` (`:elixir` or `:iex`) with Elixir's
  command-line `args`: `{exe, argv, env}`, or nil without a runtime.
  """
  def command(mode, args, root \\ @root) do
    case Path.wildcard(Path.join(root, "erts-*/bin/erlexec")) do
      [erlexec | _] ->
        shell = if mode == :iex, do: ["-user", "elixir"], else: []
        iex = if mode == :iex, do: ["--no-halt", "+iex"], else: []
        # (the packages lpm installed, system-wide: Jason and the like, as in Lepton's VM)
        packages = Enum.flat_map(package_dirs(), &["-pa", &1])
        # (iex keeps the break handler: Ctrl-C, then Ctrl-C again, quits, as
        # anywhere; a script stops at Ctrl-C. UTF-8 on a pipe too, as
        # Elixir's own `elixir` script says: else "≈" is "\x{2248}".)
        breaks = if mode == :iex, do: [], else: ["+Bd"]
        argv = breaks ++ ["+fnu", "-noshell", "-kernel", "standard_io_encoding", "unicode"] ++ shell ++ packages ++ ["-boot", Path.join(root, "bin/start_clean"), "-s", "elixir", "start_cli", "-extra"] ++ iex ++ args
        {erlexec, argv, %{"BINDIR" => Path.dirname(erlexec), "ROOTDIR" => root, "EMU" => "beam", "PROGNAME" => "erl"}}

      [] ->
        nil
    end
  end

  @doc "The compiled code of the packages lpm installed (`Lepton.Pkg`)."
  def package_dirs, do: Path.wildcard(Path.join(Lepton.Pkg.root(), "*/ebin")) |> Enum.sort()

  # `-S mix` (iex -S mix) finds `mix` on PATH and loads it as Elixir: the image's.
  @elixir_bin "/usr/lib/lepton/elixir-bin"

  @doc "Run `mode` with `args` for `ctx`, as its user: the exit status."
  def run(mode, args, ctx) do
    case command(mode, args) do
      nil ->
        Lepton.IO.err(ctx, "#{mode}: no Erlang runtime to run it with")
        1

      {exe, argv, extra} ->
        user = Lepton.Users.lookup(ctx.user) || Lepton.Users.get("root")

        env =
          ctx.env
          |> Map.merge(extra)
          |> Map.put_new("LANG", "C.UTF-8")
          |> Map.put("HOME", ctx.env["HOME"] || user.home)
          |> then(&Map.put(&1, "PATH", @elixir_bin <> ":" <> (&1["PATH"] || "/usr/local/bin:/usr/bin:/bin")))
          |> then(&Map.merge(&1, Lepton.MixVM.git_env(&1["PATH"])))

        Lepton.Apps.Terminal.run(Lepton.Chroot.script(), [exe | argv], ctx, user, env)
    end
  end
end
