defmodule Lepton.Persist.UnlockSSH do
  @moduledoc """
  Unlocking an encrypted data partition over SSH (`data ssh on`), for a
  machine without anyone at its console: a VM on another computer.

  While Lepton waits for the disk's password at boot
  (`Lepton.Persist.Crypt.ask/1`), and the partition is set to allow it,
  a small SSH server listens on port 2222 (`ssh -p 2222 alice@HOST`).
  Only public keys log in, and only the keys of the accounts that open
  the disk, copied into its header (the account's `~/.ssh/authorized_keys`
  can't be read: it is on the encrypted partition). After the key, it
  asks for the disk password, as the consoles do; the first right
  answer, here or there, opens the disk, and the server stops. sshd
  starts on port 22 as usual afterwards.

  Its host key is its own, kept in the header unencrypted (it has to be
  read before the disk is open): someone with the disk can read it, and
  so pretend to be this server. That is why it is apart from sshd's key
  and port, which stay encrypted: clients keep them apart, and the
  server can't be taken for sshd. Wired networks only (DHCP): Wi-Fi's
  passwords are on the encrypted partition.
  """

  require Logger

  @doc "Does header `h` let the disk be unlocked over SSH?"
  def enabled?(h), do: is_binary(h[:ssh_host_key]) and (h[:ssh_keys] || []) != []

  @doc "The port in header `h`."
  def port(h), do: h[:ssh_port] || 2222

  @doc "The host key in header `h`: `{:ok, key}` or `:error`."
  def host_key(h) do
    with {:ok, pem} <- Base.decode64(h[:ssh_host_key] || ""),
         {:ok, [{key, _} | _]} <- :ssh_file.decode_ssh_file(:private, :any, pem, :ignore) do
      {:ok, key}
    else
      _ -> :error
    end
  catch
    _, _ -> :error
  end

  @doc "Is `key` one of `user`'s keys in header `h`?"
  def authorized?(h, user, key) do
    blob = Lepton.SSH.blob(key)

    Enum.any?(h[:ssh_keys] || [], fn {name, line} ->
      name == to_string(user) and Enum.any?(Lepton.SSHD.authorized_keys(line), &(Lepton.SSH.blob(&1) == blob))
    end)
  end

  @doc """
  Start the server for header `h`. A right password sends `parent`
  `{:unlocked, master, who, secret}`, as a console does. `{:ok, daemon}`
  or `{:error, why}`.
  """
  def start(h, parent, opts \\ []) do
    :ssh.start()

    with {:ok, key} <- host_key(h) do
      :ssh.daemon(opts[:port] || port(h), [
        key_cb: {__MODULE__.Keys, header: h, host_key: key},
        auth_methods: ~c"publickey",
        ssh_cli: {__MODULE__.Channel, [header: h, parent: parent]},
        subsystems: [],
        tcpip_tunnel_in: false,
        tcpip_tunnel_out: false,
        id_string: ~c"Lepton_unlock",
        max_sessions: 4,
        connectfun: fn user, {ip, _}, _ -> Logger.info("unlock: #{user} from #{:inet.ntoa(ip)}") end,
        failfun: fn user, {ip, _}, _ -> Logger.info("unlock: refused #{user} from #{:inet.ntoa(ip)}") end
      ] ++ Lepton.PostQuantum.ssh_opts())
    else
      :error -> {:error, "the unlock server's host key can't be read"}
    end
  end

  def stop(daemon), do: :ssh.stop_daemon(daemon)

  defmodule Keys do
    @moduledoc false
    @behaviour :ssh_server_key_api

    @impl true
    def host_key(:"ssh-ed25519", opts), do: {:ok, opts[:key_cb_private][:host_key]}
    def host_key(_alg, _opts), do: {:error, :no_key}

    @impl true
    def is_auth_key(key, user, opts), do: Lepton.Persist.UnlockSSH.authorized?(opts[:key_cb_private][:header], user, key)
  end

  defmodule Channel do
    @moduledoc false
    # A session: the disk password asked on the client's terminal.
    @behaviour :ssh_server_channel

    alias Lepton.TTY

    @tries 3

    @impl true
    def init(opts), do: {:ok, %{opts: opts, conn: nil, ch: nil, pty: nil, tty: nil, asker: nil}}

    @impl true
    def handle_msg({:ssh_channel_up, ch, conn}, st), do: {:ok, %{st | ch: ch, conn: conn}}

    def handle_msg({:asked, status}, st) do
      :ssh_connection.exit_status(st.conn, st.ch, status)
      :ssh_connection.send_eof(st.conn, st.ch)
      {:stop, st.ch, st}
    end

    def handle_msg(_msg, st), do: {:ok, st}

    @impl true
    def handle_ssh_msg({:ssh_cm, conn, {:pty, ch, want, {term, cols, rows, _, _, _}}}, st) do
      reply(conn, want, true, ch)
      {:ok, %{st | pty: {to_string(term), {max(rows, 2), max(cols, 10)}}}}
    end

    def handle_ssh_msg({:ssh_cm, conn, {req, ch, want}}, st) when req in [:shell], do: start(st, conn, ch, want)
    def handle_ssh_msg({:ssh_cm, conn, {:exec, ch, want, _cmd}}, st), do: start(st, conn, ch, want)

    def handle_ssh_msg({:ssh_cm, conn, {:data, ch, 0, data}}, st) do
      :ssh_connection.adjust_window(conn, ch, byte_size(data))
      if st.tty, do: TTY.input(st.tty, data)
      {:ok, st}
    end

    def handle_ssh_msg({:ssh_cm, _, {:closed, ch}}, st), do: {:stop, ch, st}

    def handle_ssh_msg({:ssh_cm, conn, {_request, ch, want, _}}, st) when is_boolean(want) do
      reply(conn, want, false, ch)
      {:ok, st}
    end

    def handle_ssh_msg(_msg, st), do: {:ok, st}

    @impl true
    def terminate(_reason, st) do
      for pid <- [st.asker, st.tty], pid != nil, do: Process.exit(pid, :kill)
      :ok
    end

    defp reply(_conn, false, _ok, _ch), do: :ok
    defp reply(conn, true, ok, ch), do: :ssh_connection.reply_request(conn, true, if(ok, do: :success, else: :failure), ch)

    # Without a terminal (`ssh HOST command`): the password can't be typed
    # unseen, so say how instead.
    defp start(%{pty: nil} = st, conn, ch, want) do
      reply(conn, want, true, ch)
      :ssh_connection.send(conn, ch, 1, "This Lepton is waiting for its disk password: log in with a terminal (ssh -t -p #{st.opts[:header] |> Lepton.Persist.UnlockSSH.port()} ...) to type it.\r\n")
      send(self(), {:asked, 1})
      {:ok, st}
    end

    defp start(%{asker: nil, pty: {term, size}} = st, conn, ch, want) do
      reply(conn, want, true, ch)
      {:ok, tty} = TTY.start(backend: {Lepton.SSHD.Channel.Backend, {conn, ch, size}}, name: "unlock", term: term, auto_probe: false)
      me = self()
      %{header: h, parent: parent} = Map.new(st.opts)

      asker =
        spawn(fn ->
          ctx = Lepton.Session.login_ctx(tty, "ssh")
          Lepton.IO.write(ctx, "Lepton OS #{Lepton.Init.version()} on #{Lepton.Sys.hostname()}: the data on its disk is encrypted.\r\n")
          send(me, {:asked, ask(ctx, h, parent, @tries)})
        end)

      {:ok, %{st | tty: tty, asker: asker}}
    end

    defp start(st, conn, ch, want) do
      reply(conn, want, false, ch)
      {:ok, st}
    end

    defp ask(_ctx, _h, _parent, 0), do: 1

    defp ask(ctx, h, parent, tries) do
      case Lepton.Setup.read_secret(ctx, "Disk password: ", :disk_password) do
        secret when is_binary(secret) and secret != "" ->
          case Lepton.Persist.Crypt.open_key(h, secret) do
            {:ok, master, who} ->
              send(parent, {:unlocked, master, who, secret})
              Lepton.IO.write(ctx, "Unlocked: Lepton is starting. Log in as usual in a moment (ssh, port 22).\r\n")
              0

            :error ->
              Process.sleep(1500)
              Lepton.IO.write(ctx, "Sorry, that doesn't open it.\r\n")
              ask(ctx, h, parent, tries - 1)
          end

        _ ->
          if Lepton.Setup.answered?(:disk_password),
            do: (Lepton.IO.write(ctx, "Unlocked elsewhere: Lepton is starting.\r\n"); 0),
            else: ask(ctx, h, parent, tries - 1)
      end
    end
  end
end
