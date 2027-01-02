defmodule Lepton.TTYTest do
  use ExUnit.Case

  alias Lepton.TTY
  alias Lepton.TTY.Capture

  test "serial-style terminals are re-measured and raw readers get a resize event" do
    {:ok, tty} = TTY.start(backend: {Capture, nil}, auto_probe: true, probe_interval: 30)
    :ok = TTY.set_mode(tty, :raw)
    %{backend: {_, agent}} = :sys.get_state(tty)

    # The TTY asks the terminal for its size (cursor position report)...
    assert eventually(fn -> Capture.output(agent) =~ "\e[6n" end)
    # ...and the terminal answers with a new size.
    TTY.input(tty, "\e[50;160R")
    assert TTY.read_key(tty, 1000) == {:resize, 50, 160}
    assert TTY.size(tty) == {50, 160}

    # Same size again: no event. Implausible answers are ignored.
    assert eventually(fn -> :sys.get_state(tty).probe_sent != nil end)
    TTY.input(tty, "\e[50;160R")
    assert TTY.read_key(tty, 200) == :timeout
    assert eventually(fn -> :sys.get_state(tty).probe_sent != nil end)
    TTY.input(tty, "\e[1;2R")
    assert TTY.read_key(tty, 200) == :timeout
    assert TTY.size(tty) == {50, 160}
  end

  test "terminals that report their own size are not probed" do
    {:ok, tty} = TTY.start(backend: {Capture, nil})
    :ok = TTY.set_mode(tty, :raw)
    %{backend: {_, agent}, auto_probe: auto} = :sys.get_state(tty)
    refute auto
    Process.sleep(100)
    refute Capture.output(agent) =~ "\e[6n"
  end

  defp eventually(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(20); eventually(fun, tries - 1)
    end
  end

  test "read_key with a timeout loses no key that comes as it gives up (ssh reads keys that way)" do
    {:ok, tty} = TTY.start(backend: {Capture, nil})
    TTY.set_mode(tty, :raw)
    n = 300
    me = self()

    reader =
      spawn_link(fn ->
        collect = fn collect, got ->
          if length(got) == n do
            send(me, {:keys, Enum.reverse(got)})
          else
            case TTY.read_key(tty, 1) do
              :timeout -> collect.(collect, got)
              key -> collect.(collect, [key | got])
            end
          end
        end

        collect.(collect, [])
      end)

    for i <- 1..n do
      TTY.input(tty, <<?a + rem(i, 26)>>)
      if rem(i, 3) == 0, do: Process.sleep(1)
    end

    assert_receive {:keys, keys}, 10_000
    assert keys == for(i <- 1..n, do: <<?a + rem(i, 26)>>)
    Process.unlink(reader)
  end

  test "what was typed and not read when a program takes the keys is type-ahead for it (a line editor after a command)" do
    {:ok, tty} = TTY.start(backend: {Capture, nil})
    # (typed while the terminal is cooked: lines, a part of one, then C-d)
    TTY.input(tty, "ls\rec")
    :ok = TTY.set_mode(tty, :raw)
    assert for(_ <- 1..5, do: TTY.read_key(tty, 500)) == ["l", "s", "RET", "e", "c"]
    assert TTY.read_key(tty, 100) == :timeout
    :ok = TTY.set_mode(tty, :cooked)
    TTY.input(tty, "x\r\x04")
    :ok = TTY.set_mode(tty, :raw)
    assert for(_ <- 1..3, do: TTY.read_key(tty, 500)) == ["x", "RET", "C-d"]
  end
end
