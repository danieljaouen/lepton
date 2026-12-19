defmodule Lepton.Wikipedia.Server do
  @moduledoc """
  A user's `kiwix-serve`: started as the user, on 127.0.0.1, with the ZIM
  files it was given; stopped with this process, and when one of the files
  goes (its drive was pulled out).
  """

  use GenServer, restart: :temporary

  alias Lepton.Wikipedia

  # The same port each time if it's free, so Firefox's history and bookmarks hold.
  @port 8484
  @check_ms 5_000
  # (opening a 120 GB file on a sleeping USB drive takes a while)
  @start_ms 60_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: name(opts[:user]), timeout: @start_ms + 10_000)

  defp name(user), do: {:global, {__MODULE__, user || "root"}}

  @doc "What `user`'s server serves: `{:ok, paths, port}` or `:not_running`."
  def books(user), do: ask(GenServer.whereis(name(user)), :books, :not_running)

  @doc "The files' names in its addresses."
  def names(user), do: ask(GenServer.whereis(name(user)), :names, [])

  @doc "Stop it, and wait for the program to end."
  def stop(user), do: ask(GenServer.whereis(name(user)), :stop, :not_running)

  @doc "Stop the servers with a file in `dir`."
  def release(dir) do
    for {__MODULE__, _} = n <- :global.registered_names(), do: ask(:global.whereis_name(n), {:release, dir}, :ok)
    :ok
  end

  defp ask(pid, msg, default) when is_pid(pid) do
    GenServer.call(pid, msg, @start_ms + 10_000)
  catch
    :exit, _ -> default
  end

  defp ask(_, _, default), do: default

  @impl true
  def init(opts) do
    port = free_port(opts[:port] || @port)
    launch = opts[:launch] || (&launch/3)

    with {:ok, program, os_pid} <- launch.(opts[:paths], port, opts[:user]) do
      st = %{paths: opts[:paths], port: port, program: program, os_pid: os_pid, names: [], said: []}

      case wait_ready(st, System.monotonic_time(:millisecond) + @start_ms) do
        {:ok, st} ->
          Process.send_after(self(), :check, @check_ms)
          {:ok, st}

        {:error, why} ->
          kill(st)
          {:stop, why}
      end
    else
      {:error, why} -> {:stop, why}
    end
  end

  @impl true
  def handle_call(:books, _from, st), do: {:reply, {:ok, st.paths, st.port}, st}
  def handle_call(:names, _from, st), do: {:reply, st.names, st}

  def handle_call(:stop, _from, st) do
    kill(st)
    {:stop, :normal, :ok, st}
  end

  def handle_call({:release, dir}, _from, st) do
    if Enum.any?(st.paths, &String.starts_with?(&1, dir <> "/")) do
      kill(st)
      {:stop, :normal, :ok, st}
    else
      {:reply, :ok, st}
    end
  end

  @impl true
  def handle_info(:check, st) do
    if Enum.all?(st.paths, &File.exists?/1) do
      Process.send_after(self(), :check, @check_ms)
      {:noreply, st}
    else
      kill(st)
      {:stop, :normal, st}
    end
  end

  def handle_info({program, {:exit_status, _}}, %{program: program} = st), do: {:stop, :normal, st}
  def handle_info(_, st), do: {:noreply, st}

  # -- the program ------------------------------------------------------------------------------------

  defp launch(paths, port, user) do
    me = Lepton.Users.get(user || "root") || Lepton.Users.get("root")
    prefix = Lepton.Apps.dir("kiwix-tools")
    if Lepton.Sys.native?(), do: Lepton.Apps.musl_path(prefix)

    case Wikipedia.program() do
      nil ->
        {:error, "kiwix-tools isn't installed (sudo app install kiwix-tools)"}

      exe ->
        sh = if File.exists?("/bin/sh"), do: "/bin/sh", else: System.find_executable("sh")
        # (links to other sites are left as they are: they open, with the internet)
        argv = ["-c", ~S(exec "$0" "$@" 2>&1 </dev/null), exe, "-i", "127.0.0.1", "-p", to_string(port)] ++ paths
        {run, argv} = if root?(), do: Lepton.RunAs.command(me, sh, argv), else: {sh, argv}
        env = for {k, v} <- Lepton.Apps.env(prefix, %{"PATH" => "/bin:/usr/bin", "HOME" => me.home || "/"}), do: {String.to_charlist(k), String.to_charlist(v)}
        program = Port.open({:spawn_executable, run}, [:binary, {:line, 4096}, :exit_status, args: argv, cd: "/", env: env])
        {:os_pid, os_pid} = Port.info(program, :os_pid)
        Lepton.Sys.guard(os_pid, self(), 5_000)
        {:ok, program, os_pid}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp root? do
    case File.read("/proc/self/status") do
      {:ok, status} -> status =~ ~r/^Uid:\s+0\s/m
      _ -> false
    end
  end

  defp kill(%{os_pid: nil}), do: :ok

  defp kill(st) do
    Lepton.Sys.shim("kill", ["-TERM", to_string(st.os_pid)])
    Lepton.Sys.await_exit([st.os_pid], 5_000)
    :ok
  end

  # Its catalog, once it answers, names the files as its addresses do.
  defp wait_ready(st, deadline) do
    receive do
      {program, {:data, {_, line}}} when program == st.program -> wait_ready(%{st | said: [line | Enum.take(st.said, 4)]}, deadline)
      {program, {:exit_status, _}} when program == st.program -> {:error, "Kiwix didn't start: #{st.said |> Enum.reverse() |> Enum.join(" ") |> String.trim()}"}
    after
      100 ->
        case catalog(st.port) do
          {:ok, names} -> {:ok, %{st | names: names}}
          :error -> if System.monotonic_time(:millisecond) > deadline, do: {:error, "Kiwix doesn't answer"}, else: wait_ready(st, deadline)
        end
    end
  end

  defp catalog(port) do
    :inets.start()

    case :httpc.request(:get, {~c"http://127.0.0.1:#{port}/catalog/v2/entries?count=-1", []}, [timeout: 10_000, connect_timeout: 2_000], body_format: :binary) do
      {:ok, {{_, 200, _}, _, body}} -> {:ok, Regex.scan(~r{href="/content/([^"/]+)"}, body, capture: :all_but_first) |> List.flatten() |> Enum.uniq()}
      _ -> :error
    end
  end

  defp free_port(want) do
    case :gen_tcp.listen(want, ip: {127, 0, 0, 1}, reuseaddr: true) do
      {:ok, s} ->
        {:ok, port} = :inet.port(s)
        :gen_tcp.close(s)
        port

      _ ->
        free_port(0)
    end
  end
end
