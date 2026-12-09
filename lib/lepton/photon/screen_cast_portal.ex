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
      signal, as portals do. `Start` lets you pick what to share on the
      desktop (`Lepton.Photon.pick_share/1`: a window, a region, or the
      whole screen; Esc cancels), shares it (`Lepton.ScreenCast`), says
      so in a notice, and answers with the PipeWire node to read. When
      the app asked for monitors only, a window picked is shared as the
      region it covers.
    * `OpenPipeWireRemote`: a connection to that PipeWire, as a file
      descriptor (`Lepton.DBus` passes it).
    * The session's `Close` (`org.freedesktop.portal.Session`), and the
      app leaving the bus, end its sharing.
    * The properties: `AvailableSourceTypes` (monitors and windows),
      `AvailableCursorModes`, `version`.

  Firefox has asked you whether to share by then (its own prompt), and
  the picker asks what: that's the consent. The notice says what is
  being shared.

  Options of `ensure/3`, for the tests: `pick` (a function standing in
  for the picker), and what `Lepton.ScreenCast.start/1` takes.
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

  # source types: 1 a monitor, 2 a window; cursor modes: 1 hidden, 2 in the picture
  @monitor 1
  @window 2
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
      "AvailableSourceTypes" => {:variant, "u", @monitor + @window},
      "AvailableCursorModes" => {:variant, "u", @cursor_modes},
      "version" => {:variant, "u", @version}
    }
  end

  @doc "`Start`'s results: the stream, PipeWire's node `node`, `w` x `h`, of a monitor (`type` 1) or a window (2)."
  def streams(node, w, h, type \\ @monitor) do
    %{
      "streams" =>
        {:variant, "a(ua{sv})",
         [{node, %{"source_type" => {:variant, "u", type}, "position" => {:variant, "(ii)", {0, 0}}, "size" => {:variant, "(ii)", {w, h}}}}]}
    }
  end

  @doc """
  What to share, from the picker's answer and the source types the app
  asked for (`SelectSources`' `types`, a mask; nil: monitors): `{source,
  source_type, what}` (`what` for the notice), or `:cancel`. A window,
  when only monitors were asked for, is shared as the region it covers
  (`window_rect`, its place now).
  """
  def source(picked, types, window_rect \\ fn _ -> nil end)
  def source(:cancel, _types, _), do: :cancel
  def source({:ok, :screen}, _types, _), do: {:screen, @monitor, "your screen"}
  def source({:ok, {:rect, x, y, w, h}}, _types, _), do: {{:rect, x, y, w, h}, @monitor, "part of your screen"}

  def source({:ok, {:window, key, title}}, types, window_rect) do
    what = if title in [nil, ""], do: "a window", else: "the window “#{title}”"

    cond do
      Bitwise.band(types || @monitor, @window) != 0 -> {{:window, key}, @window, what}
      r = window_rect.(key) -> {Tuple.insert_at(r, 0, :rect), @monitor, what}
      true -> {:screen, @monitor, "your screen"}
    end
  end

  def source(_other, _types, _), do: :cancel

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

  # What you picked: shared (sharing is the portal's, ended with the session).
  def handle_info({:picked, session, request, picked}, st) do
    case Map.get(st.sessions, session) do
      nil ->
        {:noreply, st}

      s ->
        s = %{s | picking: false}

        case source(picked, s.types, &window_rect/1) do
          :cancel ->
            # (1: the user canceled)
            respond(st, request, s.sender, 1, %{})
            {:noreply, put_in(st.sessions[session], s)}

          {source, type, what} ->
            case Lepton.ScreenCast.start(Keyword.merge([user: st.user, source: source], st.opts)) do
              {:ok, info} ->
                respond(st, request, s.sender, 0, streams(info.node, info.width, info.height, type))
                notice("Sharing #{what}", "A call in Firefox sees it until you stop sharing there.")
                {:noreply, put_in(st.sessions[session], %{s | sharing: true, source: source, what: what})}

              {:error, reason} ->
                Logger.warning("screen sharing: #{reason}")
                notice("Your screen can't be shared", reason)
                respond(st, request, s.sender, 2, %{})
                {:noreply, put_in(st.sessions[session], s)}
            end
        end
    end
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
    {{:reply, "o", [request]}, put_in(st.sessions[session], %{sender: sender, sharing: false, picking: false, source: nil, what: nil, types: nil, remote: nil})}
  end

  defp method(@screencast, "SelectSources", [session, options], msg, st) do
    request = request_path(msg[:sender], options)

    case Map.get(st.sessions, session) do
      nil ->
        respond(st, request, msg[:sender], 2, %{})
        {{:reply, "o", [request]}, st}

      s ->
        respond(st, request, msg[:sender], 0, %{})
        {{:reply, "o", [request]}, put_in(st.sessions[session], %{s | types: options["types"]})}
    end
  end

  # The picker waits on you: it runs on its own, and the answer comes
  # later (`:picked`), as the request's Response.
  defp method(@screencast, "Start", [session, _parent, options], msg, st) do
    request = request_path(msg[:sender], options)

    case Map.get(st.sessions, session) do
      %{sharing: false, picking: false} = s ->
        me = self()
        pick = st.opts[:pick] || fn -> Lepton.Photon.pick_share(Lepton.Photon) end

        spawn(fn ->
          picked =
            try do
              pick.()
            catch
              # (no desktop to pick on: the screen)
              :exit, _ -> {:ok, :screen}
            end

          send(me, {:picked, session, request, picked})
        end)

        {{:reply, "o", [request]}, put_in(st.sessions[session], %{s | picking: true})}

      _ ->
        # (no such session, or it's sharing already)
        respond(st, request, msg[:sender], 2, %{})
        {{:reply, "o", [request]}, st}
    end
  end

  defp method(@screencast, "OpenPipeWireRemote", [session, _options], _msg, st) do
    with %{sharing: true} = s <- Map.get(st.sessions, session),
         %{socket: path} <- Lepton.ScreenCast.info(s.source),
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
          Lepton.ScreenCast.stop(s.source)
          notice("Stopped sharing #{s.what}", "The call no longer sees it.")
        end
        send(st.conn, {:dbus_send, %{type: :signal, path: path, interface: @session, member: "Closed", destination: s.sender, signature: "a{sv}", body: [%{}]}})
        %{st | sessions: sessions}
    end
  end

  # A window's place on the desktop now (for one shared as a region).
  defp window_rect(key) do
    with photon when photon != nil <- Process.whereis(Lepton.Photon),
         {:ok, {x, y, w, h}} <- Lepton.Photon.window_rect(photon, key) do
      {x, y, w, h}
    else
      _ -> nil
    end
  catch
    _, _ -> nil
  end

  defp notice(summary, body) do
    if photon = Process.whereis(Lepton.Photon), do: Lepton.Photon.notify(photon, summary, body: body, app: "Firefox")
  catch
    _, _ -> :ok
  end
end
