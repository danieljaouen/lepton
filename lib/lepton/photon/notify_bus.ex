defmodule Lepton.Photon.NotifyBus do
  @moduledoc """
  The desktop notification service (`org.freedesktop.Notifications`,
  version 1.2 of the specification) on an app's D-Bus session bus, so
  that Firefox's notifications (a download finished, a site's alerts)
  and other apps' show as Photon's (`Lepton.Photon.notify/3`).

  One process for each bus (`ensure/1`, when an app starts its bus:
  `Lepton.Apps`), connected as Lepton, owning the name and serving
  `/org/freedesktop/Notifications`:

    * `Notify` shows one (or updates it: `replaces_id`), with its app's
      name, title and text; the `urgency` hint (0 low, 1 normal, 2
      critical) and the timeout are kept. Actions aren't offered.
    * `CloseNotification` takes one down.
    * `GetCapabilities` (`body`) and `GetServerInformation`.
    * `NotificationClosed` is sent when one goes (expired, clicked away,
      closed).

  It ends when its bus does (the app's last window closed).
  """


  alias Lepton.DBus

  @name "org.freedesktop.Notifications"
  @path "/org/freedesktop/Notifications"

  @doc "Serve notifications on the bus at `path`, unless that's done already."
  def ensure(path) do
    key = {__MODULE__, path}

    case :global.whereis_name(key) do
      pid when is_pid(pid) ->
        {:ok, pid}

      _ ->
        me = self()
        pid = spawn(fn -> init(path, key, me) end)

        receive do
          {^pid, result} -> result
        after
          5000 -> {:error, :timeout}
        end
    end
  end

  defp init(path, key, caller) do
    with :yes <- :global.register_name(key, self()),
         {:ok, conn} <- DBus.connect(path),
         # (DO_NOT_QUEUE: 4; 1 is "primary owner")
         {:ok, [1]} <- DBus.call(conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName", "su", [@name, 4]) do
      me = self()
      :ok = DBus.export(conn, @path, fn member, args, _msg -> handle(member, args, me) end)
      Process.monitor(conn)
      send(caller, {self(), {:ok, self()}})
      loop(conn)
    else
      other ->
        send(caller, {self(), {:error, other}})
    end
  end

  # Closed notifications are said on the bus; the connection gone, this ends.
  defp loop(conn) do
    receive do
      {:notice_closed, id, reason} ->
        send(conn, {:dbus_send, %{type: :signal, path: @path, interface: @name, member: "NotificationClosed", signature: "uu", body: [id, reason]}})
        loop(conn)

      {:DOWN, _, :process, ^conn, _} ->
        :ok

      _ ->
        loop(conn)
    end
  end

  @doc false
  # A method call to /org/freedesktop/Notifications.
  def handle(member, args, server) do
    photon = Process.whereis(Lepton.Photon)

    case {member, args} do
      {"Notify", [app, replaces, _icon, summary, body, _actions, hints, timeout]} ->
        if photon do
          id = Lepton.Photon.notify(photon, summary, body: strip(body), app: app, urgency: urgency(hints), timeout: timeout, replaces: replaces, notify: server)
          {:reply, "u", [id]}
        else
          # (no desktop: nowhere to show it, but the app needn't know)
          {:reply, "u", [0]}
        end

      {"CloseNotification", [id]} ->
        if photon, do: Lepton.Photon.close_notice(photon, id)
        {:reply, "", []}

      {"GetCapabilities", []} ->
        {:reply, "as", [["body"]]}

      {"GetServerInformation", []} ->
        {:reply, "ssss", ["Photon", "Lepton", Lepton.Init.version(), "1.2"]}

      _ ->
        {:error, "org.freedesktop.DBus.Error.UnknownMethod", "#{member} isn't a method of #{@name}"}
    end
  end

  defp urgency(hints) when is_map(hints) do
    case Map.get(hints, "urgency") do
      0 -> :low
      2 -> :critical
      _ -> :normal
    end
  end

  defp urgency(_), do: :normal

  # The body may hold markup (<b>, <a href>, &amp;): the text, without it.
  defp strip(body) do
    body
    |> String.replace(~r/<[^>]*>/, "")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&apos;", "'")
    |> String.replace("&amp;", "&")
  end
end
