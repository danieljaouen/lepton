defmodule Lepton.Proc do
  @moduledoc """
  The process table.

  Every Lepton process is a BEAM process; this table gives it a Unix-style
  integer PID, a parent, a command line and a controlling terminal so that
  `ps`, `kill`, `jobs` and `fg` have something to talk about.
  """

  use GenServer

  @table :lepton_proc
  # native (OS) programs: {os_pid, the Lepton pids it runs under}
  @natives :lepton_native

  # (`handles`: the signals its program catches, a shell's trap: they come as a
  # message, {:signal, :term | :hup}, and it carries on; an interactive shell's
  # `cwd` and `fg`, the command it waits for: for tmux to save, Lepton.Mux.Resurrect;
  # a login shell's `login`: %{user:, line:, from:, at:}, what `who` lists, as utmp;
  # `user`: the account it runs as, `ps`'s and `lsof`'s USER, who may `kill` it:
  # given when it starts, else its parent's; sudo changes it while it runs)
  defstruct [:pid, :beam, :ppid, :cmd, :tty, :started, :cwd, :fg, :login, :user, state: :running, handles: []]

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Spawn a new Lepton process running `fun.(lepton_pid)`; returns
  `{lepton_pid, beam_pid}`, or `{lepton_pid, beam_pid, monitor_ref}` with
  `monitor: true`. The monitor is set up before the process is released,
  so even a process that exits immediately reports its real exit reason.
  """
  def spawn(cmd, opts \\ [], fun) do
    parent = opts[:ppid] || current()
    tty = opts[:tty]

    beam =
      Kernel.spawn(fn ->
        receive do
          {:go, pid} -> fun.(pid)
        end
      end)

    pid = GenServer.call(__MODULE__, {:register, beam, parent, cmd, tty, opts[:user]})
    ref = if opts[:monitor], do: Process.monitor(beam)
    send(beam, {:go, pid})
    if ref, do: {pid, beam, ref}, else: {pid, beam}
  end

  @doc "Register an already-running BEAM process (e.g. a login shell)."
  def register(beam, cmd, opts \\ []) do
    GenServer.call(__MODULE__, {:register, beam, opts[:ppid] || 1, cmd, opts[:tty], opts[:user]})
  end

  @doc """
  Run `fun` with process `pid` counted as `user`'s (sudo's command: `ps`,
  `lsof` and `kill` see root's process while it runs), then as before.
  """
  def as_user(pid, user, fun) do
    case is_integer(pid) && lookup(pid) do
      %__MODULE__{user: before} ->
        GenServer.call(__MODULE__, {:put, pid, %{user: user}})

        try do
          fun.()
        after
          GenServer.call(__MODULE__, {:put, pid, %{user: before}})
        end

      _ ->
        fun.()
    end
  end

  @doc "The account process `pid` (an entry, or a PID) runs as: \"root\" when unknown."
  def user(%__MODULE__{user: user}), do: user || "root"
  def user(pid) when is_integer(pid), do: user(lookup(pid) || %__MODULE__{})

  @doc """
  Note `pid` as a login session (utmp's record): `user` logged in on
  `line` (`ttyAMA0`, `pts/0`), from `from` (an SSH client's address, or
  nil), now. It lasts as long as the process.
  """
  def login(pid, user, line, from) do
    GenServer.call(__MODULE__, {:login, pid, %{user: user, line: line, from: from, at: System.os_time(:second)}})
  end

  @doc "The login sessions (see `login/4`), the earliest first."
  def logins, do: for(p <- list(), p.login, do: Map.merge(p.login, %{pid: p.pid, tty: p.tty})) |> Enum.sort_by(&{&1.at, &1.pid})

  @doc """
  A pseudo-terminal's number for an SSH session's terminal (`pts/N`): the
  lowest free, kept while `owner` lives.
  """
  def reserve_pts(owner \\ self()), do: GenServer.call(__MODULE__, {:pts, owner})

  def current do
    case lookup_beam(self()) do
      %__MODULE__{pid: pid} -> pid
      nil -> 1
    end
  end

  def list do
    if :ets.whereis(@table) == :undefined do
      []
    else
      @table |> :ets.tab2list() |> Enum.map(&elem(&1, 1)) |> Enum.sort_by(& &1.pid)
    end
  end

  def lookup(pid) when is_integer(pid) do
    case :ets.whereis(@table) != :undefined && :ets.lookup(@table, pid) do
      [{_, entry}] -> entry
      _ -> nil
    end
  end

  def lookup_beam(beam) do
    if :ets.whereis(@table) == :undefined do
      nil
    else
      Enum.find(list(), &(&1.beam == beam))
    end
  end

  @doc """
  Note native program `os_pid` as run by Lepton process `owner` (a BEAM
  pid), so that it counts as part of that process and its ancestors:
  `svc stop` waits for a service's native programs to exit (`natives/1`).
  """
  def own_native(os_pid, owner) do
    if :ets.whereis(@natives) != :undefined, do: :ets.insert(@natives, {os_pid, ancestors(lookup_beam(owner))})
    :ok
  end

  @doc "The OS pids of the native programs still running under Lepton process `pid` (see `own_native/2`)."
  def natives(nil), do: []

  def natives(pid) do
    if :ets.whereis(@natives) == :undefined do
      []
    else
      for {os_pid, under} <- :ets.tab2list(@natives),
          Lepton.Sys.os_alive?(os_pid) || (:ets.delete(@natives, os_pid) && false),
          pid in under,
          do: os_pid
    end
  end

  defp ancestors(%__MODULE__{pid: 1}), do: []
  defp ancestors(%__MODULE__{pid: pid, ppid: ppid}), do: [pid | ancestors(lookup(ppid))]
  defp ancestors(_), do: []

  def set_state(pid, state), do: GenServer.cast(__MODULE__, {:state, pid, state})

  @doc "Set fields of process `pid`'s entry (`cwd:`, `fg:`, `user:`)."
  def put(pid, fields) when is_integer(pid), do: GenServer.cast(__MODULE__, {:put, pid, Map.new(fields)})
  def put(_, _), do: :ok

  @doc "The signals (`:term`, `:hup`) process `pid` catches itself: they come to it as messages instead of ending it."
  def handle_signals(pid, sigs), do: GenServer.cast(__MODULE__, {:handles, pid, sigs})

  @doc "Deliver a signal. Returns :ok or {:error, reason}."
  def signal(pid, sig) when is_integer(pid) do
    case lookup(pid) do
      nil ->
        {:error, :esrch}

      %{pid: 1} ->
        {:error, :eperm}

      %{beam: beam} ->
        case sig do
          s when s in [:kill, 9] ->
            Process.exit(beam, :kill)

          s when s in [:stop, :tstp, 19, 20] ->
            :erlang.suspend_process(beam)
            set_state(pid, :stopped)

          s when s in [:cont, 18] ->
            :erlang.resume_process(beam)
            set_state(pid, :running)

          s ->
            name = if s in [:hup, 1], do: :hup, else: :term
            send(beam, {:signal, name})
            # (unless it catches that one: a shell with a trap for it)
            if name not in Map.get(lookup(pid) || %{}, :handles, []), do: Process.exit(beam, :terminated)
        end

        :ok
    end
  end

  @doc """
  Signal process `pid` and every process it started (by parent PID), the
  deepest first: what stops a service, or a command whose `lepton` client
  went away, with all it runs (a server it started too).
  """
  def signal_tree(nil, _sig), do: :ok

  def signal_tree(pid, sig) do
    procs = list()
    tree = descendants([pid], procs, [pid])
    for p <- Enum.reverse(tree), do: signal(p, sig)
    :ok
  end

  defp descendants([], _procs, acc), do: acc

  defp descendants(parents, procs, acc) do
    kids = for p <- procs, p.ppid in parents, p.pid not in acc, do: p.pid
    descendants(kids, procs, acc ++ kids)
  end

  @doc """
  Hang up terminal `tty`: terminate every process it is the controlling
  terminal of (its shell, and what the shell started: `top`, a pipeline,
  background jobs), as closing a terminal window does on Unix. Apps
  started without a terminal (Firefox) carry on.
  """
  def hangup(nil), do: :ok

  def hangup(tty) do
    for %{tty: ^tty, pid: pid} <- list(), pid != 1, do: signal(pid, :hup)
    :ok
  end

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, :set])
    :ets.new(@natives, [:named_table, :public, :set])
    init_entry = %__MODULE__{pid: 1, beam: Process.whereis(:init) || self(), ppid: 0, cmd: "init", tty: nil, started: now(), user: "root"}
    :ets.insert(@table, {1, init_entry})
    {:ok, %{next: 100, pts: %{}}}
  end

  @impl true
  def handle_call({:register, beam, ppid, cmd, tty, user}, _from, state) do
    pid = state.next
    Process.monitor(beam)
    user = user || with([{_, parent}] <- :ets.lookup(@table, ppid), do: parent.user, else: (_ -> nil))
    entry = %__MODULE__{pid: pid, beam: beam, ppid: ppid, cmd: cmd, tty: tty, started: now(), user: user}
    :ets.insert(@table, {pid, entry})
    {:reply, pid, %{state | next: pid + 1}}
  end

  def handle_call({:login, pid, info}, _from, state) do
    case :ets.lookup(@table, pid) do
      [{_, e}] -> :ets.insert(@table, {pid, %{e | login: info}})
      _ -> :ok
    end

    {:reply, :ok, state}
  end

  def handle_call({:put, pid, fields}, _from, state) do
    {:noreply, state} = handle_cast({:put, pid, fields}, state)
    {:reply, :ok, state}
  end

  def handle_call({:pts, owner}, _from, state) do
    used = Map.values(state.pts)
    n = Enum.find(Stream.iterate(0, &(&1 + 1)), &(&1 not in used))
    {:reply, n, %{state | pts: Map.put(state.pts, Process.monitor(owner), n)}}
  end

  @impl true
  def handle_cast({:handles, pid, sigs}, state) do
    case :ets.lookup(@table, pid) do
      [{_, e}] -> :ets.insert(@table, {pid, %{e | handles: sigs}})
      _ -> :ok
    end

    {:noreply, state}
  end

  def handle_cast({:put, pid, fields}, state) do
    case :ets.lookup(@table, pid) do
      [{_, e}] -> :ets.insert(@table, {pid, Map.merge(e, Map.take(fields, [:cwd, :fg, :user]))})
      _ -> :ok
    end

    {:noreply, state}
  end

  def handle_cast({:state, pid, s}, state) do
    case :ets.lookup(@table, pid) do
      [{_, e}] -> :ets.insert(@table, {pid, %{e | state: s}})
      _ -> :ok
    end

    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, beam, _}, state) do
    for {pid, %{beam: ^beam}} <- :ets.tab2list(@table), do: :ets.delete(@table, pid)
    {:noreply, %{state | pts: Map.delete(Map.get(state, :pts, %{}), ref)}}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
