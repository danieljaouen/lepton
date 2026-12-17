defmodule Lepton.Shell do
  @moduledoc """
  `lsh`, the Lepton shell.

  A POSIX-flavoured shell whose interactive behaviour follows the user's
  zsh setup: oh-my-zsh's emacs line editing (`bindkey -e`), history
  autosuggestions and syntax highlighting, aliases imported from
  `~/.zshrc`, and a starship-style prompt configured by
  `~/.config/starship.toml`.

  Startup files, in order: `/etc/lshrc`, `~/.zshrc` (imported, see
  `Lepton.Shell.Zshrc`), `~/.lshrc`.
  """

  alias Lepton.{Ctx, Pipe}
  alias Lepton.Shell.{Exec, LineEditor, Parser, Prompt, Zshrc}

  defstruct ctx: nil,
            aliases: %{},
            status: 0,
            jobs: %{},
            next_job: 1,
            last_bg: nil,
            positional: [],
            name: "lsh",
            started: 0,
            exit: nil,
            interrupted: false,
            history: [],
            # history expansion's last :s replacement ({old, new}), for :& and :s//new/
            hist_sub: nil,
            # set -e doesn't apply while this is above 0: in a condition, or before && / ||
            errexit_off: 0,
            # functions (name => body), traps ("EXIT", "INT", ... => commands; "" ignores),
            # local variables' frames (each %{name => value before, or :unset}),
            # how deep in function calls and sourced files (for return)
            functions: %{},
            traps: %{},
            locals: [],
            func_depth: 0,
            sourcing: 0,
            options: %{},
            interactive: false,
            dirstack: [],
            last_command: nil,
            command_started: nil,
            last_duration: 0,
            # break/continue: {:break | :continue, levels} while unwinding loops
            loop_ctl: nil,
            loop_depth: 0

  @history_file ".lsh_history"
  @history_limit 10_000

  def new(ctx, opts \\ []) do
    %__MODULE__{
      ctx: ctx,
      started: System.monotonic_time(:millisecond),
      interactive: Keyword.get(opts, :interactive, false),
      positional: Keyword.get(opts, :args, []),
      options: Keyword.get(opts, :options, %{}),
      name: Keyword.get(opts, :name, "lsh")
    }
  end

  # -- interactive -------------------------------------------------------------------

  @doc "Run an interactive login shell on `ctx.tty` until it exits."
  def login(ctx) do
    pid = Lepton.Proc.register(self(), "-lsh", tty: ctx.tty, user: ctx.user)
    Lepton.Proc.login(pid, ctx.user, line(ctx.tty), ctx.env["SSH_CLIENT"] && hd(String.split(ctx.env["SSH_CLIENT"])))
    ctx = %{ctx | pid: pid}
    shell = new(ctx, interactive: true) |> load_rc() |> load_history()
    repl(shell)
  end

  # (the terminal's name, as `who` and `ps` show it: ttyAMA0, tty1, pts/0)
  defp line(nil), do: "?"

  defp line(tty) do
    Lepton.TTY.name(tty) |> String.replace_prefix("/dev/", "")
  catch
    :exit, _ -> "?"
  end

  @doc "An interactive (non-login) shell, e.g. inside a multiplexer pane."
  def interactive(ctx, opts \\ []) do
    shell = new(ctx, interactive: true) |> load_rc() |> load_history()

    # (a restored tmux pane: the program it was running, run again)
    shell =
      case opts[:run] do
        nil -> shell
        src -> publish_cwd(shell); eval(src, shell)
      end

    if shell.exit, do: exit_trap(shell).exit, else: repl(shell)
  end

  defp repl(shell) do
    publish_cwd(shell)
    {notices, shell} = Exec.reap(shell)
    Enum.each(notices, &Lepton.IO.puts(shell.ctx.stderr, &1))
    flush_signals()

    case read_command(shell, Prompt.render(shell), "") do
      :eof ->
        if map_size(shell.jobs) > 0 and not shell.options["warned_jobs"] do
          Lepton.IO.puts(shell.ctx.stderr, "lsh: you have suspended jobs.")
          repl(put_in(shell.options["warned_jobs"], true))
        else
          shell = exit_trap(shell)
          shell.exit || shell.status
        end

      {:ok, "", shell} ->
        repl(shell)

      {:ok, src, shell} ->
        shell = remember(shell, src)
        t0 = System.monotonic_time(:millisecond)
        shell = eval(src, %{shell | interrupted: false})
        shell = %{shell | last_duration: System.monotonic_time(:millisecond) - t0}
        if shell.exit, do: exit_trap(shell).exit, else: repl(shell)
    end
  end

  # Reads a complete command, prompting with PS2 while the input is incomplete.
  defp read_command(shell, prompt, acc) do
    case LineEditor.read(shell, prompt) do
      :eof when acc == "" ->
        :eof

      :eof ->
        {:ok, "", shell}

      :cancel ->
        {:ok, "", %{shell | status: 130}}

      {:ok, line} ->
        case Lepton.Shell.History.expand(line, shell.history, shell.hist_sub) do
          {:error, msg} ->
            Lepton.IO.write(shell.ctx.stderr, "lsh: #{msg}\n")
            {:ok, "", %{shell | status: 1}}

          {:ok, line, info} ->
            shell = %{shell | hist_sub: info.last}
            src = if acc == "", do: line, else: acc <> "\n" <> line
            # (the command as expanded is shown, as bash and zsh do; :p shows it
            # and keeps it in the history without running it)
            if info.changed, do: Lepton.IO.write(shell.ctx.stdout, line <> "\n")

            cond do
              info.print ->
                {:ok, "", remember(shell, String.trim(src))}

              true ->
                case Parser.parse(src, shell.aliases) do
                  {:error, :incomplete} -> read_command(shell, Prompt.continuation(), src)
                  _ -> {:ok, String.trim(src), shell}
                end
            end
        end
    end
  end

  # (tmux saves where each pane's shell is: Lepton.Mux.Resurrect)
  defp publish_cwd(%{ctx: %{pid: pid, cwd: cwd}}) do
    if Process.get(:lsh_published_cwd) != cwd do
      Process.put(:lsh_published_cwd, cwd)
      Lepton.Proc.put(pid, cwd: cwd)
    end
  end

  defp flush_signals do
    receive do
      {:signal, _} -> flush_signals()
    after
      0 -> :ok
    end
  end

  @doc "History expansion of `line` (`Lepton.Shell.History`): the line, or it as it was when there's an error."
  def expand_history(line, shell) do
    case Lepton.Shell.History.expand(line, shell.history, shell.hist_sub) do
      {:ok, line, _} -> line
      {:error, _} -> line
    end
  end

  # -- evaluation ----------------------------------------------------------------------

  @doc "Parse and run `src` in `shell`; returns the updated shell."
  def eval(src, shell) do
    # set -v: what's read, as it's read
    if shell.options["verbose"] == true, do: Lepton.IO.write(shell.ctx.stderr, String.trim_trailing(src, "\n") <> "\n")

    case Parser.parse(src, shell.aliases) do
      # set -n: read, not run (a script's syntax checked; not at a prompt)
      {:ok, _ast} when is_map_key(shell.options, "noexec") and :erlang.map_get("noexec", shell.options) == true and not shell.interactive ->
        %{shell | status: 0}

      {:ok, ast} ->
        try do
          Exec.run(ast, shell)
        rescue
          e ->
            Lepton.IO.write(shell.ctx.stderr, "lsh: #{Exception.message(e)}\n")
            %{shell | status: 1}
        end

      {:error, :incomplete} ->
        Lepton.IO.write(shell.ctx.stderr, "lsh: unexpected end of input\n")
        %{shell | status: 2}

      {:error, msg} ->
        Lepton.IO.write(shell.ctx.stderr, "lsh: #{msg}\n")
        %{shell | status: 2}
    end
  end

  @doc "Run `src` with stdout captured; returns {output, status}."
  def capture(src, shell) do
    {:ok, pipe} = Pipe.open()
    parent = self()

    reader =
      spawn(fn ->
        Pipe.set_reader(pipe, self())
        send(parent, {:captured, self(), Lepton.IO.read_all(pipe)})
      end)

    # (a subshell: the parent's traps aren't its own, except ignored signals)
    traps = Map.filter(shell.traps, fn {_, cmd} -> cmd == "" end)
    result = eval(src, %{shell | ctx: %{shell.ctx | stdout: pipe}, interactive: false, traps: traps}) |> exit_trap()
    Pipe.close_write(pipe)

    receive do
      {:captured, ^reader, out} -> {out, result.exit || result.status}
    end
  end

  @doc """
  Non-interactive entry point (`lsh -c`, scripts, tests). Options:
  `:cwd`, `:env`, `:stdin`, `:stdout`, `:stderr`, `:args`, `:rc` (load rc files).
  Returns the exit status.
  """
  def run_string(src, opts \\ []) do
    shell = script_shell(opts)
    shell = eval(src, shell) |> exit_trap()
    shell.exit || shell.status
  end

  @doc """
  The EXIT trap, when the shell (a script, `lsh -c`, a subshell, a
  prompt) ends: run once, keeping the exit status unless it `exit`s.
  """
  def exit_trap(shell) do
    case Map.get(shell.traps, "EXIT") do
      cmd when cmd in [nil, ""] ->
        shell

      cmd ->
        status = shell.exit || shell.status
        result = eval(cmd, %{shell | traps: Map.delete(shell.traps, "EXIT"), exit: nil})
        %{result | exit: result.exit || status, traps: Map.delete(shell.traps, "EXIT")}
    end
  end

  @doc "Like run_string/2 but returns {stdout, status}."
  def run_capture(src, opts \\ []) do
    shell = script_shell(opts)
    {out, status} = capture(src, shell)
    {out, status}
  end

  defp script_shell(opts) do
    gl = Process.group_leader()
    stdout = opts[:stdout] || gl

    ctx = %Ctx{
      cwd: opts[:cwd] || default_cwd(),
      env: Map.merge(default_env(), Map.new(opts[:env] || %{})),
      stdin: opts[:stdin],
      stdout: stdout,
      stderr: opts[:stderr] || stdout,
      tty: opts[:tty],
      pid: Lepton.Proc.current(),
      user: opts[:user] || "root"
    }

    shell = new(ctx, args: opts[:args] || [], name: opts[:name] || "lsh", options: opts[:options] || %{})
    if opts[:rc], do: load_rc(shell), else: shell
  end

  defp default_cwd, do: if(File.dir?("/root") and Lepton.Sys.native?(), do: "/root", else: File.cwd!())

  defp default_env do
    %{"HOME" => System.get_env("HOME", "/root"), "PATH" => "/usr/local/bin:/usr/bin:/bin", "USER" => "root"}
  end

  @doc "Run an executable file: Elixir script (`.exs`) or shell script."
  def run_file(path, args, shell) do
    src = File.read!(path)

    cond do
      # (anyone but root: in a VM of their own, as themselves: Lepton.UserVM)
      (String.ends_with?(path, ".exs") or String.starts_with?(src, "#!/usr/bin/env elixir")) and Lepton.UserVM.separate?(shell.ctx) ->
        Lepton.UserVM.run(:elixir, [path | args], shell.ctx)

      String.ends_with?(path, ".exs") or String.starts_with?(src, "#!/usr/bin/env elixir") ->
        System.argv(args)
        Code.eval_string(src, [args: args, ctx: shell.ctx], file: path)
        0

      Lepton.Sys.native?() and match?(<<0x7F, "ELF", _::binary>>, src) ->
        Lepton.Commands.System.run_native(path, args, shell.ctx)

      true ->
        sub = %{shell | positional: args, name: path, interactive: false}
        result = eval(src, sub) |> exit_trap()
        result.exit || result.status
    end
  end

  # -- startup files -----------------------------------------------------------------

  def load_rc(shell) do
    home = Ctx.home(shell.ctx)

    shell
    |> source_if_exists("/etc/lshrc")
    |> Zshrc.import(Path.join(home, ".zshrc"))
    |> source_if_exists(Path.join(home, ".lshrc"))
  end

  defp source_if_exists(shell, path) do
    case File.read(path) do
      {:ok, src} -> %{eval(src, %{shell | interactive: false}) | interactive: shell.interactive, status: 0}
      _ -> shell
    end
  end

  # -- history ---------------------------------------------------------------------------

  defp history_path(shell), do: Path.join(Ctx.home(shell.ctx), @history_file)

  defp load_history(shell) do
    case File.read(history_path(shell)) do
      {:ok, text} -> %{shell | history: text |> String.split("\n", trim: true) |> Enum.reverse() |> Enum.take(@history_limit)}
      _ -> shell
    end
  end

  # inc_append_history: every command is appended as soon as it is entered.
  defp remember(shell, src) do
    if String.starts_with?(src, " ") or match?([^src | _], shell.history) do
      shell
    else
      path = history_path(shell)
      # (not in a locked encrypted home: its empty folder, which the image
      # hides once it opens; `home decrypt` found the file there. Kept in
      # the session; saved again once the home is open.)
      unless Lepton.Home.locked?(shell.ctx.user), do: Lepton.Users.own_new(shell.ctx, path, fn -> File.write(path, src <> "\n", [:append]) end)
      %{shell | history: Enum.take([src | shell.history], @history_limit)}
    end
  end

  @doc "Note the command being run (shown by `ps` and used for cmd_duration)."
  def record_command(shell, text), do: %{shell | last_command: text}
end
