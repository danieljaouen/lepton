defmodule Lepton.WikipediaTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.Wikipedia
  alias Lepton.Wikipedia.Server

  # A ZIM as far as its header goes: `sum` is where its checksum starts (its last 16 bytes).
  defp zim(path, size \\ 200, sum \\ nil) do
    File.mkdir_p!(Path.dirname(path))
    head = <<"ZIM", 4, 0::size(68)-unit(8), (sum || size - 16)::little-64>>
    File.write!(path, head <> :binary.copy(<<0>>, size - 80))
    path
  end

  # In kiwix-serve's place: its catalog, for `names`.
  defp fake(names) do
    fn _paths, port, _user ->
      {:ok, l} = :gen_tcp.listen(port, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
      body = Enum.map_join(names, &~s(<link type="text/html" href="/content/#{&1}" />))
      pid = spawn_link(fn -> answer(l, body) end)
      :ok = :gen_tcp.controlling_process(l, pid)
      {:ok, make_ref(), nil}
    end
  end

  defp answer(l, body) do
    {:ok, c} = :gen_tcp.accept(l)
    {:ok, _} = :gen_tcp.recv(c, 0, 5000)
    :gen_tcp.send(c, "HTTP/1.1 200 OK\r\ncontent-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n" <> body)
    :gen_tcp.close(c)
    answer(l, body)
  end

  test "the ZIM files at home and on the drives, whole or not" do
    dir = tmp_dir("wikipedia")
    {home, drive} = {Path.join(dir, "home"), Path.join(dir, "My Drive")}
    a = zim(Path.join(home, "Downloads/a.zim"))
    b = zim(Path.join(drive, "wiki/b.ZIM"))
    # cut short; still aria2's; too deep; not a ZIM; what macOS leaves
    c = zim(Path.join(drive, "c.zim"), 200, 5000)
    d = zim(Path.join(drive, "d.zim"))
    File.write!(d <> ".aria2", "")
    zim(Path.join(drive, "x/y/deep.zim"))
    File.write!(Path.join(drive, "page.zim"), "<html>" <> String.duplicate("x", 200))
    File.write!(Path.join(drive, "empty.zim"), "")
    zim(Path.join(drive, "._b.zim"))

    assert %{ready: ready, partial: partial} = Wikipedia.books(home, [drive, "/nowhere"])
    assert Enum.map(ready, & &1.path) == [a, b]
    assert Enum.map(partial, & &1.path) == [c, d]
    assert Wikipedia.books("/nowhere", []) == %{ready: [], partial: []}
  end

  test "served on this computer only, opened at the one Wikipedia or the list; let go of with its drive" do
    dir = tmp_dir("wikipedia")
    user = "reader-#{System.unique_integer([:positive])}"
    a = zim(Path.join(dir, "one/a.zim"))
    b = zim(Path.join(dir, "two/b.zim"))

    assert Wikipedia.stop(user) == :not_running
    assert {:ok, url, page} = Wikipedia.serve([a], user, port: 0, launch: fake(["a"]))
    assert url =~ ~r{^http://127\.0\.0\.1:\d+/viewer#a$}
    assert page =~ ~r{^http://127\.0\.0\.1:\d+/content/a/$}

    # Again: the same server. Other files: another.
    assert {:ok, ^url, ^page} = Wikipedia.serve([a], user, port: 0, launch: fn _, _, _ -> flunk("started again") end)
    assert {:ok, list, _} = Wikipedia.serve([b, a], user, port: 0, launch: fake(["a", "b"]))
    assert list =~ ~r{^http://127\.0\.0\.1:\d+/$}
    assert {:ok, [^a, ^b], _} = Server.books(user)

    # Ejecting another drive leaves it; one it reads ends it.
    Wikipedia.release(Path.join(dir, "tw"))
    assert {:ok, _, _} = Server.books(user)
    Wikipedia.release(Path.join(dir, "two"))
    assert Server.books(user) == :not_running

    # Pulled out: it notices.
    assert {:ok, _, _} = Wikipedia.serve([a], user, port: 0, launch: fake(["a"]))
    File.rm!(a)
    pid = :global.whereis_name({Server, user})
    ref = Process.monitor(pid)
    send(pid, :check)
    assert_receive {:DOWN, ^ref, _, _, :normal}, 1000

    assert {:error, "no"} = Wikipedia.serve([b], user, launch: fn _, _, _ -> {:error, "no"} end)
  end

  test "how to get one; the command" do
    assert Wikipedia.how_to_get("/media/sdb1") =~ "cd /media/sdb1\n  wget -c https://download.kiwix.org/zim/wikipedia/"
    assert Wikipedia.how_to_get("/media/My Drive") =~ "cd '/media/My Drive'\n"
    assert Wikipedia.size(127_418_087_648) == "127.4 GB"
    assert {_, 2} = sh("wikipedia what")

    home = tmp_dir("wikipedia")
    zim(Path.join(home, "Downloads/w.zim"), 2_000_000)
    assert {out, 0} = sh("wikipedia list", env: %{"HOME" => home})
    assert out =~ "#{home}/Downloads/w.zim  2.0 MB\n"
  end
end
