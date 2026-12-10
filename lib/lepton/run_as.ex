defmodule Lepton.RunAs do
  @moduledoc """
  Running native programs as a user.

  Lepton's userland is one Erlang VM running as root, so programs it
  starts run as root too, whoever is logged in. Firefox refuses that (its
  profile would be root's files in the user's home). Lepton's accounts
  are Lepton's, but their user IDs are real, so native programs can run
  as the user: through `runas UID GID PROGRAM [ARG...]`, which drops the
  supplementary groups, sets the group and user IDs, and executes
  PROGRAM with its arguments and environment.

  It also gives the program the default handling of SIGINT and SIGQUIT.
  Lepton's VM ignores them (`+Bi`: a stray signal mustn't stop the OS),
  and what is ignored is inherited across exec: without this, Ctrl-C on a
  terminal did nothing to a program that doesn't set its own handler
  (`sleep`, an `iex` started with `+Bd`). On a terminal (`terminal: true`)
  root's programs go through it too, as `runas 0 0`.

  `runas` is a static aarch64 executable of about 400 bytes, written here
  (an ELF header, one program header and 57 instructions of system calls:
  rt_sigaction, setgroups, setgid, setuid, execve; exit 126 if any of
  the last four fails). The code was assembled from the source below; it
  is position-independent and calls nothing outside itself.

      _start: sub sp, sp, #32 ; stp xzr, xzr, [sp] ; stp xzr, xzr, [sp, #16]
              rt_sigaction(SIGINT, sp, NULL, 8)     // a zeroed sigaction: SIG_DFL
              rt_sigaction(SIGQUIT, sp, NULL, 8)
              add sp, sp, #32
              ldr x19, [sp]            // argc
              add x20, sp, #8          // argv
              cmp x19, #4 ; b.lt fail
              ldr x0, [x20, #8] ; bl atoi ; mov x21, x0     // uid
              ldr x0, [x20, #16] ; bl atoi ; mov x22, x0    // gid
              setgroups(0, NULL) ; setgid(x22) ; setuid(x21) // cbnz x0, fail after each
              execve(argv[3], argv + 3, argv + argc + 1)
      fail:   exit(126)
      atoi:   x0 = decimal string -> x0 = number
  """

  @code [
    # (SIGINT and SIGQUIT back to their defaults)
    0xD10083FF, 0xA9007FFF, 0xA9017FFF,
    0xD2800040, 0x910003E1, 0xD2800002, 0xD2800103, 0xD28010C8, 0xD4000001,
    0xD2800060, 0x910003E1, 0xD2800002, 0xD2800103, 0xD28010C8, 0xD4000001,
    0x910083FF,
    0xF94003F3, 0x910023F4, 0xF100127F, 0x5400034B, 0xF9400680, 0x9400001B, 0xAA0003F5, 0xF9400A80,
    0x94000018, 0xAA0003F6, 0xD2800000, 0xD2800001, 0xD28013E8, 0xD4000001, 0xB50001E0, 0xAA1603E0,
    0xD2801208, 0xD4000001, 0xB5000160, 0xAA1503E0, 0xD2801248, 0xD4000001, 0xB50000E0, 0x8B130E82,
    0x91002042, 0xF9400E80, 0x91006281, 0xD2801BA8, 0xD4000001, 0xD2800FC0, 0xD2800BA8, 0xD4000001,
    0xD2800001, 0xD2800143, 0x38401402, 0x34000082, 0xD100C042, 0x9B030821, 0x17FFFFFC, 0xAA0103E0,
    0xD65F03C0
  ]

  @base 0x400000

  @doc "The `runas` executable's bytes (a static ELF64 aarch64 executable)."
  def executable do
    code = for i <- @code, into: <<>>, do: <<i::little-32>>
    phnum = 2
    start = 64 + phnum * 56
    size = start + byte_size(code)

    header =
      <<0x7F, "ELF", 2, 1, 1, 0, 0::64, 2::little-16, 183::little-16, 1::little-32, @base + start::little-64, 64::little-64,
        0::little-64, 0::little-32, 64::little-16, 56::little-16, phnum::little-16, 64::little-16, 0::little-16, 0::little-16>>

    # PT_LOAD (read + execute) of the whole file; PT_GNU_STACK (not executable)
    load = <<1::little-32, 5::little-32, 0::little-64, @base::little-64, @base::little-64, size::little-64, size::little-64, 0x10000::little-64>>
    stack = <<0x6474E551::little-32, 6::little-32, 0::size(5 * 64), 16::little-64>>
    header <> load <> stack <> code
  end

  @doc "Where `runas` is (written there the first time); nil off aarch64 Linux."
  def path do
    path = "/run/lepton/runas"

    cond do
      not Lepton.FD.supported?() ->
        nil

      # (the one this release writes: an older one may be there after an upgrade without a restart)
      File.stat(path) |> elem_size() == byte_size(executable()) ->
        path

      true ->
        # (written aside, then renamed: an older one may be running)
        # (one that can't be replaced, as by someone not root: kept)
        tmp = path <> ".new"

        with :ok <- File.mkdir_p(Path.dirname(path)),
             :ok <- File.write(tmp, executable()),
             :ok <- File.chmod(tmp, 0o755),
             :ok <- File.rename(tmp, path) do
          path
        else
          _ -> if File.exists?(path), do: path
        end
    end
  end

  defp elem_size({:ok, %{size: size}}), do: size
  defp elem_size(_), do: nil

  @doc """
  How to start `exe` with `args` as `user` (a `Lepton.Users` account):
  `{executable, args}`. Root, or a system without `runas`, runs it
  directly; with `terminal: true` (a program on a terminal, where Ctrl-C
  must reach it) root's goes through `runas 0 0` too.
  """
  def command(user, exe, args, opts \\ [])

  def command(%Lepton.Users{uid: uid, gid: gid}, exe, args, opts) when uid != 0 or opts == [terminal: true] do
    case path() do
      nil -> {exe, args}
      runas -> {runas, [to_string(uid), to_string(gid), exe | args]}
    end
  end

  def command(_user, exe, args, _opts), do: {exe, args}
end
