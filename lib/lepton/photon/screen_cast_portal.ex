defmodule Lepton.Photon.ScreenCastPortal do
  @moduledoc """
  Sharing the screen in calls: the desktop portal's ScreenCast interface
  (`org.freedesktop.portal.ScreenCast`, version 4) on an app's D-Bus
  session bus, so that Firefox on Wayland can share the screen in Meet,
  Zoom or Teams. Firefox asks the portal, and reads the screen from
  PipeWire (`Lepton.ScreenCast`).

  One process for each bus (`ensure/2`, when Firefox starts its bus:
  `Lepton.Apps`), connected as Lepton, owning
  `org.freedesktop.portal.Desktop` and serving
  `/org/freedesktop/portal/desktop`:

    * `CreateSession`, `SelectSources`, `Start`: each answers with a
      request's path, then its result as that request's `Response`
      signal, as portals do. `Start` shares the whole screen (Lepton has
      one: there's nothing to pick), says so in a notice, and answers
      with the PipeWire node to read.
    * `OpenPipeWireRemote`: a connection to that PipeWire, as a file
      descriptor (`Lepton.DBus` passes it).
    * The session's `Close` (`org.freedesktop.portal.Session`), and the
      app leaving the bus, end its sharing.
    * The properties: `AvailableSourceTypes` (the screen),
      `AvailableCursorModes`, `version`.

  Firefox has asked you which screen to share by then (its own prompt):
  that's the consent. The notice says the screen is being shared.
  """

  use GenServer
  require Logger

  alias Lepton.DBus

  @name "org.freedesktop.portal.Desktop"
  @path "/org/freedesktop/portal/desktop"
  @screencast "org.freedesktop.portal.ScreenCast"
  @session "org.freedesktop.portal.Session"
  @request "org.freedesktop.portal.Request"
  @props "org.freedesktop.DBus.Properties"

  # source types: 1 a monitor; cursor modes: 1 hidden, 2 in the picture
  @monitor 1
  @cursor_modes 3
  @version 4

  @doc "Serve the portal on the bus at `path`, for `user`, unless that's done already."
  def ensure(path, user, opts \\ []) do
    key = {__MODULE__, path}

    case :global.whereis_name(key) do
      pid when is_pid(pid) ->
        {:ok, pid}

      _ ->
        case GenServer.start(__MODULE__, {path, key, user, opts}) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_registered, pid}} -> {:ok, pid}
          other -> other
        end
    end
  end

  # -- answers (pure, for the tests) -------------------------------------------------------------

  @doc "A caller's unique name as it is in request and session paths: `:1.42` -> `1_42`."
  def sender_part(":" <> name), do: String.replace(name, ".", "_")
  def sender_part(name), do: String.replace(name, ".", "_")

  @doc "The path of a request (`kind` \"request\") or session (\"session\") made by `sender` with `token`."
  def handle_path(kind, sender, token), do: "#{@path}/#{kind}/#{sender_part(sender)}/#{token}"

  @doc "The ScreenCast interface's properties."
  def properties do
    %{
      "AvailableSourceTypes" => {:variant, "u", @monitor},
      "AvailableCursorModes" => {:variant, "u", @cursor_modes},
      "version" => {:variant, "u", @version}
    }
  end

  @doc "`Start`'s results: the stream, PipeWire's node `node` of the screen, `w` x `h`."
  def streams(node, w, h) do
    %{
      "streams" =>
        {:variant, "a(ua{sv})",
         [{node, %{"source_type" => {:variant, "u", @monitor}, "position" => {:variant, "(ii)", {0, 0}}, "size" => {:variant, "(ii)", {w, h}}}}]}
    }
  end

  # -- the server ------------------------------------------------------------------------------------

  @impl true
  def init({path, key, user, opts}) do
    with :yes <- :global.register_name(key, self()),
         {:ok, conn} <- DBus.connect(path, unix_fds: true),
         # (DO_NOT_QUEUE: 4; 1 is "primary owner")
         {:ok, [1]} <- DBus.call(conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName", "su", [@name, 4]),
         :ok <- DBus.subscribe(conn, "type='signal',sender='org.freedesktop.DBus',member='NameOwnerChanged'") do
      me = self()
      :ok = DBus.export(conn, @path, fn member, args, msg -> GenServer.call(me, {:method, member, args, msg}, 60_000) end)
      Process.monitor(conn)
      {:ok, %{conn: conn, user: user, opts: opts, sessions: %{}}}
    else
      :no -> {:stop, :already_running}
      other -> {:stop, other}
    end
  end

  @impl true
  def handle_call({:method, member, args, msg}, _from, st) do
    {reply, st} = method(msg[:interface], member, args, msg, st)
    {:reply, reply, st}
  end

  @impl true
  def handle_info({:dbus_signal, %{member: "NameOwnerChanged", body: [name, _old, ""]}}, st) do
    # An app left the bus: its sessions end.
    gone = for {path, %{sender: ^name}} <- st.sessions, do: path
    {:noreply, Enum.reduce(gone, st, &close_session(&2, &1))}
  end

  def handle_info({:DOWN, _, :process, conn, _}, %{conn: conn} = st), do: {:stop, :normal, st}
  def handle_info(_msg, st), do: {:noreply, st}

  @impl true
  def terminate(_reason, st) do
    for path <- Map.keys(st.sessions), do: close_session(st, path)
    :ok
  end

  # -- the methods ---------------------------------------------------------------------------------

  defp method(@props, "Get", [@screencast, prop], _msg, st) do
    case Map.fetch(properties(), prop) do
      {:ok, v} -> {{:reply, "v", [v]}, st}
      :error -> {{:error, "org.freedesktop.DBus.Error.UnknownProperty", prop}, st}
    end
  end

  defp method(@props, "GetAll", [@screencast], _msg, st), do: {{:reply, "a{sv}", [properties()]}, st}
  defp method(@props, _member, [other | _], _msg, st), do: {{:error, "org.freedesktop.DBus.Error.UnknownInterface", "#{other} isn't served here"}, st}

  defp method(@screencast, "CreateSession", [options], msg, st) do
    sender = msg[:sender]
    session = handle_path("session", sender, options["session_handle_token"] || "s#{System.unique_integer([:positive])}")
    request = request_path(sender, options)
    me = self()
    DBus.export(st.conn, session, fn member, args, m -> GenServer.call(me, {:method, member, args, m}, 60_000) end)
    respond(st, request, sender, 0, %{"session_handle" => {:variant, "s", session}})
    {{:reply, "o", [request]}, put_in(st.sessions[session], %{sender: sender, sharing: false, remote: nil})}
  end

  defp method(@screencast, "SelectSources", [session, options], msg, st) do
    request = request_path(msg[:sender], options)
    respond(st, request, msg[:sender], if(Map.has_key?(st.sessions, session), do: 0, else: 2), %{})
    {{:reply, "o", [request]}, st}
  end

  defp method(@screencast, "Start", [session, _parent, options], msg, st) do
    request = request_path(msg[:sender], options)

    s = Map.get(st.sessions, session)

    case s && !s.sharing && Lepton.ScreenCast.start(Keyword.merge([user: st.user], st.opts)) do
      v when v in [nil, false] ->
        # (no such session, or it's sharing already)
        respond(st, request, msg[:sender], 2, %{})
        {{:reply, "o", [request]}, st}

      {:ok, info} ->
        respond(st, request, msg[:sender], 0, streams(info.node, info.width, info.height))
        notice("Sharing your screen", "A call in Firefox sees your screen until you stop sharing there.")
        {{:reply, "o", [request]}, put_in(st.sessions[session], %{s | sharing: true})}

      {:error, reason} ->
        Logger.warning("screen sharing: #{reason}")
        notice("Your screen can't be shared", reason)
        respond(st, request, msg[:sender], 2, %{})
        {{:reply, "o", [request]}, st}
    end
  end

  defp method(@screencast, "OpenPipeWireRemote", [session, _options], _msg, st) do
    with %{sharing: true} = s <- Map.get(st.sessions, session),
         %{socket: path} <- Lepton.ScreenCast.info(),
         {:ok, sock} <- :socket.open(:local, :stream, :default),
         :ok <- :socket.connect(sock, %{family: :local, path: path}),
         {:ok, fd} <- :socket.getopt(sock, {:otp, :fd}) do
      # (kept open until the session ends: the message carries a copy)
      if s.remote, do: :socket.close(s.remote)
      {{:reply, "h", [0], [fd]}, put_in(st.sessions[session], %{s | remote: sock})}
    else
      _ -> {{:error, "org.freedesktop.portal.Error.Failed", "the screen isn't being shared"}, st}
    end
  end

  defp method(@session, "Close", [], msg, st), do: {{:reply, "", []}, close_session(st, msg[:path])}

  defp method(_interface, member, _args, _msg, st), do: {{:error, "org.freedesktop.DBus.Error.UnknownMethod", "#{member} isn't served here"}, st}

  defp request_path(sender, options), do: handle_path("request", sender, options["handle_token"] || "r#{System.unique_integer([:positive])}")

  # The answer, after the reply that gives the request's path (a caller
  # listens on that path from before it calls; later is safe too).
  defp respond(st, request, sender, code, results) do
    signal = %{type: :signal, path: request, interface: @request, member: "Response", destination: sender, signature: "ua{sv}", body: [code, results]}
    Process.send_after(st.conn, {:dbus_send, signal}, 30)
  end

  defp close_session(st, path) do
    case Map.pop(st.sessions, path) do
      {nil, _} ->
        st

      {s, sessions} ->
        if s.remote, do: :socket.close(s.remote)
        if s.sharing do
          Lepton.ScreenCast.stop()
          notice("Stopped sharing your screen", "The call no longer sees your screen.")
        end
        send(st.conn, {:dbus_send, %{type: :signal, path: path, interface: @session, member: "Closed", destination: s.sender, signature: "a{sv}", body: [%{}]}})
        %{st | sessions: sessions}
    end
  end

  defp notice(summary, body) do
    if photon = Process.whereis(Lepton.Photon), do: Lepton.Photon.notify(photon, summary, body: body, app: "Firefox")
  catch
    _, _ -> :ok
  end
end
