defmodule Lepton.FD do
  @moduledoc """
  Closing file descriptors the VM didn't open, `ioctl`, and `mount`.

  ERTS closes only descriptors it owns (files it opened, its sockets).
  A descriptor that arrives over a Unix socket (`SCM_RIGHTS`, as Wayland
  clients send their shared memory) has no owner, and nothing in OTP
  closes it. Nor can OTP make `ioctl` calls, which device drivers are
  controlled with (sound cards' formats and volume, input devices'
  ranges). So this module carries a small NIF: a shared object, written
  here byte by byte (no compiler), with functions that make the system
  calls. (`mount` is here for FUSE: the kernel takes the `/dev/fuse`
  descriptor from the process that mounts, so a helper program can't.)

  Displays driven through DRM (`Lepton.DRM`) need memory shared with the
  kernel: `mmap/5` maps a dumb buffer, `poke/2` and `peek/2` copy bytes
  into and out of it, and `syscall/2` makes calls (an `ioctl` whose
  structure points at other memory) with plain numbers. These work on
  raw addresses: a wrong one takes the whole VM down, so only code that
  checks its bounds (`Lepton.DRM`) uses them.

  `scale/1` draws a rectangle of a display from a copy of the desktop of
  another size (`Lepton.Photon.Scaler`): millions of small sums a frame,
  too many for Elixir.

  The library is about 2 KB: an ELF header, three program headers, a
  dynamic table and seven functions of aarch64 code. `nif_init` fills in
  the `ErlNifEntry` (its pointers are computed with PC-relative `adr`).
  `close(Fd)` shifts the small-integer term to a number and calls `svc #0`
  with `x8 = 57`. `ioctl(Fd, Request, Binary)` copies the binary into a
  new one, passes it to `svc #0` with `x8 = 29` and returns both; it calls
  four of the VM's `enif_` functions through a GOT the loader fills in
  (`R_AARCH64_GLOB_DAT` relocations), and runs on a dirty I/O scheduler.
  `poke` and `peek` call libc's `memcpy` through the same GOT. The
  library is written to `/run/lepton` (a VM of a user's own: its runtime
  folder), named after its contents so that a new version never
  overwrites one a running VM has loaded, and loaded on first use, on
  aarch64 Linux only; elsewhere the functions return
  `{:error, :unsupported}`.
  """

  import Bitwise

  @on_load :init

  @doc false
  def init do
    if supported?() do
      lib = library()
      name = "lepton_fd-" <> (:erlang.md5(lib) |> binary_part(0, 6) |> Base.encode16(case: :lower))

      Enum.find_value(nif_dirs(), fn dir ->
        path = Path.join(dir, name)

        with :ok <- File.mkdir_p(dir), :ok <- write_new(path <> ".so", lib) do
          _ = :erlang.load_nif(String.to_charlist(path), 0)
          true
        else
          _ -> nil
        end
      end)
    end

    # Loading the module never fails because of the NIF: close/1 says so instead.
    :ok
  end

  # /run/lepton is root's; a VM of a user's own writes its runtime folder (or the temporary one).
  defp nif_dirs do
    user = System.get_env("XDG_RUNTIME_DIR")
    ["/run/lepton"] ++ if(user, do: [Path.join(user, "lepton")], else: []) ++ [Path.join(System.tmp_dir!(), "lepton-#{System.get_env("USER", "user")}")]
  end

  # A library already there (the same contents: its name says so) is kept:
  # rewriting it in place would change the code under a VM that has it loaded.
  defp write_new(path, lib) do
    if File.read(path) == {:ok, lib} do
      :ok
    else
      tmp = path <> ".#{System.unique_integer([:positive])}"

      with :ok <- File.write(tmp, lib) do
        File.rename(tmp, path)
      end
    end
  end

  @doc "Close descriptor `fd` of this process."
  def close(fd) when is_integer(fd) and fd > 2 do
    nif_close(fd) |> result()
  catch
    :error, :unsupported -> {:error, :unsupported}
  end

  def close(_fd), do: {:error, :einval}

  defp result(n) when is_integer(n) and n < 0, do: {:error, errno(-n)}
  defp result(n) when is_integer(n), do: :ok
  defp result(other), do: other

  @doc false
  def nif_close(_fd), do: :erlang.nif_error(:unsupported)

  @doc """
  `ioctl(2)`: `request` on descriptor `fd` (or a raw file Lepton opened),
  with `arg` the structure the request reads and writes, as bytes. The
  kernel works on a copy. Returns `{:ok, result, arg}` with the copy as
  the kernel left it, or `{:error, errno}`.
  """
  def ioctl(fd, request, arg \\ <<>>)

  def ioctl(fd, request, arg) when is_integer(fd) and is_integer(request) and is_binary(arg) do
    case nif_ioctl(fd, request, arg) do
      {n, _} when n < 0 -> {:error, errno(-n)}
      {n, out} -> {:ok, n, out}
    end
  catch
    :error, :unsupported -> {:error, :unsupported}
  end

  def ioctl(file, request, arg) do
    <<fd::native-32>> = :prim_file.get_handle(file)
    ioctl(fd, request, arg)
  end

  @doc false
  def nif_ioctl(_fd, _request, _arg), do: :erlang.nif_error(:unsupported)

  @doc """
  The `mount` system call (a FUSE mount needs the `/dev/fuse` descriptor
  to be this process's, so it can't be done by a helper program).
  """
  def mount(source, target, type, flags, data) do
    strings = [source, target, type, data]
    {offsets, blob} = Enum.map_reduce(strings, 40, fn s, off -> {off, off + byte_size(s) + 1} end)
    [src, tgt, typ, dat] = offsets
    _ = blob
    bin = <<src::little-64, tgt::little-64, typ::little-64, flags::little-64, dat::little-64>> <> Enum.map_join(strings, &(&1 <> <<0>>))
    nif_mount(bin) |> result()
  catch
    :error, :unsupported -> {:error, :unsupported}
  end

  @doc false
  def nif_mount(_bin), do: :erlang.nif_error(:unsupported)

  # Small integers (60 bits, signed): every address and size here is one.
  defguardp small(n) when is_integer(n) and n >= -0x7FFFFFFFFFFFFFF and n <= 0x7FFFFFFFFFFFFFF

  @doc """
  A system call by number (aarch64: `ioctl` 29, `mmap` 222, `munmap`
  215), with up to six integer arguments. Returns `{:ok, result}` or
  `{:error, errno}`.
  """
  def syscall(nr, args) when small(nr) and is_list(args) and length(args) <= 6 do
    if Enum.all?(args, &small/1) do
      [a, b, c, d, e, g] = args ++ List.duplicate(0, 6 - length(args))

      case nif_syscall(nr, a, b, c, d, e, g) do
        n when n < 0 and n > -4096 -> {:error, errno(-n)}
        n -> {:ok, n}
      end
    else
      {:error, :einval}
    end
  catch
    :error, :unsupported -> {:error, :unsupported}
  end

  @doc false
  def nif_syscall(_nr, _a, _b, _c, _d, _e, _f), do: :erlang.nif_error(:unsupported)

  @doc """
  Map `len` bytes of descriptor `fd` (a raw file or a number; `-1`, with
  `flags` including MAP_ANONYMOUS, for plain memory) at `offset`, shared.
  Returns `{:ok, address}`.
  """
  def mmap(len, prot, flags, fd, offset) do
    syscall(222, [0, len, prot, flags, fd_number(fd), offset])
  end

  @doc "Unmap what `mmap/5` mapped."
  def munmap(addr, len), do: with({:ok, _} <- syscall(215, [addr, len]), do: :ok)

  @doc """
  `ioctl(2)` with `arg` an address (memory mapped with `mmap/5`): for
  structures that point at other memory, which `ioctl/3`'s copy can't.
  """
  def ioctl_at(fd, request, addr), do: syscall(29, [fd_number(fd), request, addr])

  defp fd_number(fd) when is_integer(fd), do: fd

  defp fd_number(file) do
    <<fd::native-32>> = :prim_file.get_handle(file)
    fd
  end

  @doc """
  Copy `bytes` to address `addr`. Nothing is checked: the caller makes
  sure the memory is mapped and large enough.
  """
  def poke(addr, bytes) when small(addr) and addr > 0 and is_binary(bytes) do
    nif_poke(addr, bytes)
    :ok
  catch
    :error, :unsupported -> {:error, :unsupported}
  end

  @doc "`len` bytes at address `addr`, as a binary (unchecked, as `poke/2`)."
  def peek(addr, len) when small(addr) and addr > 0 and is_integer(len) and len >= 0 do
    nif_peek(addr, len)
  catch
    :error, :unsupported -> {:error, :unsupported}
  end

  @doc false
  def nif_poke(_addr, _bytes), do: :erlang.nif_error(:unsupported)
  @doc false
  def nif_peek(_addr, _len), do: :erlang.nif_error(:unsupported)

  @doc """
  Pixels resampled, as a new binary of `w * h` of them (4 bytes each).
  `job` is eight 64-bit little-endian numbers: the source's address and
  the bytes in a row of it, `w`, `h`, the weights in an entry of the
  column and the row table, where in `job` the row table starts, and 0;
  then the tables. An entry is 32-bit numbers: the byte offset of the
  first source pixel (of the first row), then the weights, which sum to
  256. Nothing is checked, as with `poke/2` (`Lepton.Photon.Scaler` makes
  the jobs).
  """
  def scale(job) when is_binary(job) and byte_size(job) >= 64, do: nif_scale(job)

  @doc false
  def nif_scale(_job), do: :erlang.nif_error(:unsupported)

  @errnos %{1 => :eperm, 2 => :enoent, 4 => :eintr, 5 => :eio, 9 => :ebadf, 11 => :eagain, 12 => :enomem, 13 => :eacces, 16 => :ebusy, 19 => :enodev, 22 => :einval,
            25 => :enotty, 28 => :enospc, 32 => :epipe, 38 => :enosys, 77 => :ebadfd, 95 => :eopnotsupp}
  defp errno(n), do: Map.get(@errnos, n, n)

  def supported? do
    :os.type() == {:unix, :linux} and :erlang.system_info(:system_architecture) |> to_string() |> String.starts_with?("aarch64")
  end

  # -- the shared object ------------------------------------------------------------------------

  @module "Elixir.Lepton.FD"

  # nif_ioctl(env, argc, argv): ioctl(Fd, Request, a copy of Binary) ->
  # {Result, Copy}. Assembled (clang -target aarch64-linux-gnu) from:
  #
  #     stp x29, x30, [sp, #-96]! ; mov x29, sp
  #     stp x19, x20, [sp, #16] ; stp x21, x22, [sp, #32]
  #     mov x19, x0 ; mov x20, x2                      // env, argv
  #     enif_inspect_binary(env, argv[2], sp + 48)     // cbz x0, badarg
  #     x21 = enif_make_new_binary(env, bin.size, sp + 88)
  #     copy bin.size bytes from bin.data to x21       // ldrb/strb loop
  #     x0 = ioctl(argv[0] >> 4, argv[1] >> 4, x21)    // mov x8, #29 ; svc #0
  #     sp[48], sp[56] = x0 << 4 | 0xf, the new binary
  #     return enif_make_tuple_from_array(env, sp + 48, 2)
  #   badarg: return enif_make_badarg(env)
  #
  # The functions are called through the four GOT slots at the end
  # (`ldr x16, slot ; blr x16`), in @imports order.
  @ioctl_code [
    0xA9BA7BFD, 0x910003FD, 0xA90153F3, 0xA9025BF5, 0xAA0003F3, 0xAA0203F4, 0xAA1303E0, 0xF9400A81,
    0x9100C3E2, 0x58000570, 0xD63F0200, 0xB4000440, 0xAA1303E0, 0xF9401BE1, 0x910163E2, 0x580004F0,
    0xD63F0200, 0xAA0003F5, 0xF9401FE1, 0xF9401BE2, 0xD2800003, 0xEB02007F, 0x540000AA, 0x38636824,
    0x38236AA4, 0x91000463, 0x17FFFFFB, 0xF9400280, 0x9344FC00, 0xF9400681, 0x9344FC21, 0xAA1503E2,
    0xD28003A8, 0xD4000001, 0xD37CEC00, 0xB2400C00, 0xF9001BE0, 0xF9402FE1, 0xF9001FE1, 0xAA1303E0,
    0x9100C3E1, 0xD2800042, 0x580001D0, 0xD63F0200, 0x14000004, 0xAA1303E0, 0x58000190, 0xD63F0200,
    0xA9425BF5, 0xA94153F3, 0xA8C67BFD, 0xD65F03C0,
    # the GOT
    0, 0, 0, 0, 0, 0, 0, 0
  ]
  @ioctl_got 52 * 4
  # (memcpy is libc's, which the VM has loaded: poke and peek copy with it)
  @imports ["enif_inspect_binary", "enif_make_new_binary", "enif_make_tuple_from_array", "enif_make_badarg", "memcpy"]

  # nif_mount(env, argc, argv): mount(p + p[0], p + p[1], p + p[2], p[3],
  # p + p[4]) where p is the binary's data: offsets of the source, target,
  # type and data strings, and the flags. Returns the result as a small
  # integer (-errno). Assembled from:
  #
  #     stp x29, x30, [sp, #-80]! ; mov x29, sp ; str x19, [sp, #16]
  #     mov x19, x0 ; ldr x1, [x2] ; add x2, sp, #24
  #     enif_inspect_binary(env, argv[0], sp + 24)    // cbz x0, badarg
  #     x9 = bin.data ; x0..x4 = the strings and flags ; mov x8, #40 ; svc #0
  #     return x0 << 4 | 0xf
  #   badarg: return enif_make_badarg(env)
  #
  # Words 6 and 25 load GOT slots 0 and 3 (patched in `library/0`).
  @mount_code [
    0xA9BB7BFD, 0x910003FD, 0xF9000BF3, 0xAA0003F3, 0xF9400041, 0x910063E2, :got0, 0xD63F0200,
    0xB4000200, 0xF94013E9, 0xF940012A, 0x8B0A0120, 0xF940052A, 0x8B0A0121, 0xF940092A, 0x8B0A0122,
    0xF9400D23, 0xF940112A, 0x8B0A0124, 0xD2800508, 0xD4000001, 0xD37CEC00, 0xB2400C00, 0x14000004,
    0xAA1303E0, :got3, 0xD63F0200, 0xF9400BF3, 0xA8C57BFD, 0xD65F03C0
  ]

  # nif_syscall(env, argc, argv): Nr and six arguments, small integers;
  # returns x0 (a result, or -errno) as one.
  defp syscall_fn do
    [
      ldp(9, 10, 2, 0),
      ldp(11, 12, 2, 16),
      ldp(13, 14, 2, 32),
      ldr(15, 2, 48),
      asr4(8, 9),
      asr4(0, 10),
      asr4(1, 11),
      asr4(2, 12),
      asr4(3, 13),
      asr4(4, 14),
      asr4(5, 15),
      # svc #0
      0xD4000001,
      # lsl x0, x0, #4 ; orr x0, x0, #0xf
      0xD37CEC00,
      0xB2400C00,
      ret()
    ]
  end

  # nif_poke(env, argc, argv): memcpy(Addr, Binary's data, its size);
  # returns 0. `at` is where it goes, `got` the GOT's address.
  defp poke_fn(at, got) do
    [
      stp_pre(29, 30, 31, -80),
      # mov x29, sp
      0x910003FD,
      stp(19, 20, 31, 16),
      mov(20, 0),
      ldr(19, 2, 0),
      ldr(1, 2, 8),
      add(2, 31, 32),
      ldr_literal(16, got + 0 * 8, at + 7 * 4),
      blr16(),
      # cbz x0, badarg (word 19)
      cbz(0, (19 - 9) * 4),
      asr4(0, 19),
      ldr(1, 31, 40),
      ldr(2, 31, 32),
      ldr_literal(16, got + 4 * 8, at + 13 * 4),
      blr16(),
      movz(0, 0xF),
      # out (word 16)
      ldp(19, 20, 31, 16),
      ldp_post(29, 30, 31, 80),
      ret(),
      # badarg (word 19)
      mov(0, 20),
      ldr_literal(16, got + 3 * 8, at + 20 * 4),
      blr16(),
      b(16 - 22)
    ]
  end

  # nif_peek(env, argc, argv): a new binary of Len bytes, memcpy'd from Addr.
  defp peek_fn(at, got) do
    [
      stp_pre(29, 30, 31, -48),
      0x910003FD,
      stp(19, 20, 31, 16),
      ldr(9, 2, 0),
      asr4(19, 9),
      ldr(9, 2, 8),
      asr4(20, 9),
      mov(1, 20),
      add(2, 31, 32),
      ldr_literal(16, got + 1 * 8, at + 9 * 4),
      blr16(),
      mov(1, 19),
      mov(2, 20),
      ldr_literal(16, got + 4 * 8, at + 13 * 4),
      blr16(),
      ldr(0, 31, 32),
      ldp(19, 20, 31, 16),
      ldp_post(29, 30, 31, 48),
      ret()
    ]
  end

  # nif_scale(env, argc, argv): see scale/1. For each pixel, the sum over
  # the rows of its block of (the row's weight times the sum over the
  # columns of the column's weight times the pixel), four channels at a
  # time (v1 a row's sum, v0 the block's), over 65536.
  #
  #   x1 source, x2 bytes a row, x3 w, x4 rows left, x5 columns a block,
  #   x6 rows a block, x7 column table, x8 row table, x9 pixels left,
  #   x10 column entry, x11 the block's row, x12 its pixel
  defp scale_fn(at, got) do
    [
      stp_pre(29, 30, 31, -80),
      0x910003FD,
      stp(19, 20, 31, 16),
      mov(19, 0),
      ldr(1, 2, 0),
      # (an ErlNifBinary at sp + 32, the new binary's term at sp + 72)
      add(2, 31, 32),
      ldr_literal(16, got + 0 * 8, at + 6 * 4),
      blr16(),
      # cbz x0, badarg (word 64)
      cbz(0, (64 - 8) * 4),
      ldr(20, 31, 40),
      ldr(9, 20, 16),
      ldr(10, 20, 24),
      # mul x1, x9, x10 ; lsl x1, x1, #2
      0x9B007C00 ||| 10 <<< 16 ||| 9 <<< 5 ||| 1,
      0xD37EF400 ||| 1 <<< 5 ||| 1,
      mov(0, 19),
      add(2, 31, 72),
      ldr_literal(16, got + 1 * 8, at + 16 * 4),
      blr16(),
      ldr(1, 20, 0),
      ldr(2, 20, 8),
      ldr(3, 20, 16),
      ldr(4, 20, 24),
      ldr(5, 20, 32),
      ldr(6, 20, 40),
      add(7, 20, 64),
      ldr(8, 20, 48),
      add_reg(8, 20, 8),
      # a row (word 27)
      ldr_w_post4(11, 8),
      add_reg(11, 1, 11),
      mov(9, 3),
      mov(10, 7),
      # a pixel (word 31)
      ldr_w_post4(12, 10),
      add_reg(12, 11, 12),
      # movi v0.2d, #0
      0x6F00E400,
      mov(13, 8),
      mov(14, 6),
      # a row of its block (word 36)
      mov(15, 12),
      mov(16, 10),
      mov(17, 5),
      # movi v1.2d, #0
      0x6F00E401,
      # a pixel of that (word 40): ldr s2, [x15], #4 ; uxtl v2.8h, v2.8b
      ldr_s_post4(2, 15),
      0x2F08A400 ||| 2 <<< 5 ||| 2,
      # ldr s3, [x16], #4 ; umlal v1.4s, v2.4h, v3.h[0]
      ldr_s_post4(3, 16),
      0x2F402000 ||| 3 <<< 16 ||| 2 <<< 5 ||| 1,
      subs1(17),
      b_ne(40 - 45),
      # ldr s3, [x13], #4 ; mla v0.4s, v1.4s, v3.s[0]
      ldr_s_post4(3, 13),
      0x6F800000 ||| 3 <<< 16 ||| 1 <<< 5 ||| 0,
      add_reg(12, 12, 2),
      subs1(14),
      b_ne(36 - 50),
      # rshrn v0.4h, v0.4s, #16 ; xtn v0.8b, v0.8h ; str s0, [x0], #4
      0x0F108C00,
      0x0E212800,
      0xBC004400,
      mov(10, 16),
      subs1(9),
      b_ne(31 - 56),
      mov(8, 13),
      subs1(4),
      b_ne(27 - 59),
      ldr(0, 31, 72),
      # out (word 61)
      ldp(19, 20, 31, 16),
      ldp_post(29, 30, 31, 80),
      ret(),
      # badarg (word 64)
      mov(0, 19),
      ldr_literal(16, got + 3 * 8, at + 65 * 4),
      blr16(),
      b(61 - 67)
    ]
  end

  @doc "The NIF library's bytes (an ELF64 aarch64 shared object)."
  def library do
    # Layout (one RWX load segment at address 0):
    #   ELF header, program headers, .dynsym, .dynstr, .hash, .rela.dyn,
    #   .dynamic, strings, ErlNifEntry, ErlNifFunc[3], code (nif_init,
    #   nif_close, nif_ioctl and its GOT, nif_mount)
    ehdr = 64
    phnum = 3
    dynsym = ehdr + phnum * 56
    nsyms = 2 + length(@imports)
    dynstr = dynsym + nsyms * 24
    names = ["nif_init" | @imports]

    {name_off, dynstr_len} = Enum.map_reduce(names, 1, fn n, off -> {off, off + byte_size(n) + 1} end)
    dynstr_bytes = IO.iodata_to_binary([0 | Enum.map(names, &[&1, 0])])

    hash = align(dynstr + dynstr_len, 8)
    rela = align(hash + (3 + nsyms) * 4, 8)
    dynamic = rela + length(@imports) * 24
    dyn_count = 9
    strings = dynamic + dyn_count * 16

    # {name, arity, flags}: flags 2 runs it on a dirty I/O scheduler
    # (ioctl may block, draining sound say; so may mount and syscall), 1 on
    # a dirty CPU one (scale: milliseconds for a whole display).
    nifs = [{"close", 1, 0}, {"ioctl", 3, 2}, {"mount", 1, 2}, {"syscall", 7, 2}, {"poke", 2, 0}, {"peek", 2, 0}, {"scale", 1, 1}]
    strs = [module: @module, variant: "beam.vanilla", min_erts: "erts-14.0"] ++ for({n, _, _} <- nifs, do: {String.to_atom(n), "nif_" <> n})

    {str_off, strings_end} =
      Enum.map_reduce(strs, strings, fn {k, s}, off -> {{k, off}, off + byte_size(s) + 1} end)

    str_off = Map.new(str_off)
    entry = align(strings_end, 8)
    funcs = entry + 96
    code = funcs + length(nifs) * 32

    # nif_close(env, argc, argv): close(argv[0] >> 4). Success returns
    # argv[0]; failure returns -errno as a small integer.
    close_fn = [
      ldr(9, 2, 0),
      # asr x0, x9, #4 (small integer term -> number)
      0x9344FD20,
      # mov x8, #57 (close)
      0xD2800728,
      # svc #0
      0xD4000001,
      # cbnz x0, +12
      0xB5000060,
      ldr(0, 2, 0),
      ret(),
      # lsl x0, x0, #4 ; orr x0, x0, #0xf (number -> small integer term)
      0xD37CEC00,
      0xB2400C00,
      ret()
    ]

    # nif_init(): fill in the entry's and the functions' pointers, return the entry.
    init_len = 10 + 4 * length(nifs) + 1
    close_at = code + init_len * 4
    # (nif_ioctl's GOT must be 8-byte aligned)
    ioctl_at = align(close_at + length(close_fn) * 4, 8)
    got = ioctl_at + @ioctl_got
    mount_at = got + length(@imports) * 8
    syscall_at = mount_at + length(@mount_code) * 4
    poke_at = syscall_at + length(syscall_fn()) * 4
    peek_at = poke_at + length(poke_fn(0, 0)) * 4
    scale_at = peek_at + length(peek_fn(0, 0)) * 4
    at = %{"scale" => scale_at, "close" => close_at, "ioctl" => ioctl_at, "mount" => mount_at, "syscall" => syscall_at, "poke" => poke_at, "peek" => peek_at}

    head = [
      {:adr, 0, entry},
      {:adr, 1, str_off.module},
      str(1, 0, 8),
      {:adr, 1, funcs},
      str(1, 0, 24),
      {:adr, 1, str_off.variant},
      str(1, 0, 64),
      {:adr, 1, str_off.min_erts},
      str(1, 0, 88),
      {:adr, 2, funcs}
    ]

    per_nif =
      nifs
      |> Enum.with_index()
      |> Enum.flat_map(fn {{n, _, _}, i} ->
        [{:adr, 1, str_off[String.to_atom(n)]}, str(1, 2, i * 32), {:adr, 1, at[n]}, str(1, 2, i * 32 + 16)]
      end)

    init =
      (head ++ per_nif ++ [ret()])
      |> Enum.with_index()
      |> Enum.map(fn
        {{:adr, rd, target}, i} -> adr(rd, target, code + i * 4)
        {w, _} -> w
      end)

    ^init_len = length(init)

    words = fn list -> for i <- list, into: <<>>, do: <<i::little-32>> end
    mount_fn =
      @mount_code
      |> Enum.with_index()
      |> Enum.map(fn
        {:got0, i} -> ldr_literal(16, got, mount_at + i * 4)
        {:got3, i} -> ldr_literal(16, got + 3 * 8, mount_at + i * 4)
        {w, _} -> w
      end)

    code_bin =
      # (@ioctl_code ends with room for four GOT slots; the fifth is padding)
      pad(pad(words.(init ++ close_fn), ioctl_at - code) <> words.(@ioctl_code), mount_at - code) <> words.(mount_fn) <>
        words.(syscall_fn()) <> words.(poke_fn(poke_at, got)) <> words.(peek_fn(peek_at, got)) <> words.(scale_fn(scale_at, got))
    size = code + byte_size(code_bin)

    header =
      <<0x7F, "ELF", 2, 1, 1, 0, 0::64, 3::little-16, 183::little-16, 1::little-32, 0::little-64, ehdr::little-64, 0::little-64,
        0::little-32, ehdr::little-16, 56::little-16, phnum::little-16, 64::little-16, 0::little-16, 0::little-16>>

    phdrs =
      phdr(1, 7, 0, size, 0x10000) <>
        phdr(2, 6, dynamic, dyn_count * 16, 8) <>
        # PT_GNU_STACK: no executable stack
        <<0x6474E551::little-32, 6::little-32, 0::little-64, 0::little-64, 0::little-64, 0::little-64, 0::little-64, 16::little-64>>

    # nif_init is defined here; the enif_ functions are the VM's (undefined, global functions).
    [init_name | import_names] = name_off

    syms =
      <<0::size(24 * 8)>> <>
        <<init_name::little-32, 0x12, 0, 1::little-16, code::little-64, length(init) * 4::little-64>> <>
        for(off <- import_names, into: <<>>, do: <<off::little-32, 0x12, 0, 0::little-16, 0::little-64, 0::little-64>>)

    # One bucket, holding nif_init; every chain ends at once.
    hash_bin = <<1::little-32, nsyms::little-32, 1::little-32>> <> :binary.copy(<<0::little-32>>, nsyms)

    # R_AARCH64_GLOB_DAT: the loader puts each function's address in its GOT slot.
    rela_bin =
      for i <- 0..(length(@imports) - 1), into: <<>>,
          do: <<got + i * 8::little-64, (2 + i) <<< 32 ||| 1025::little-64, 0::little-64>>

    dyn =
      for {tag, val} <- [{4, hash}, {5, dynstr}, {6, dynsym}, {10, dynstr_len}, {11, 24}, {7, rela}, {8, byte_size(rela_bin)}, {9, 24}, {0, 0}],
          into: <<>>,
          do: <<tag::little-64, val::little-64>>

    string_bin = for {_, s} <- strs, into: <<>>, do: <<s::binary, 0>>

    # ErlNifEntry {major, minor, name, num_of_funcs, funcs, load, reload,
    # upgrade, unload, vm_variant, options, sizeof(ErlNifResourceTypeInit),
    # min_erts}: the pointers are filled in by nif_init.
    entry_bin =
      <<2::little-32, 17::little-32, 0::64, length(nifs)::little-32, 0::32, 0::64, 0::64, 0::64, 0::64, 0::64, 0::64, 1::little-32, 0::32, 40::little-64, 0::64>>

    # ErlNifFunc {name, arity, fptr, flags}
    funcs_bin = for {_, arity, flags} <- nifs, into: <<>>, do: <<0::64, arity::little-32, 0::32, 0::64, flags::little-32, 0::32>>

    [
      {0, header},
      {ehdr, phdrs},
      {dynsym, syms},
      {dynstr, dynstr_bytes},
      {hash, hash_bin},
      {rela, rela_bin},
      {dynamic, dyn},
      {strings, string_bin},
      {entry, entry_bin},
      {funcs, funcs_bin},
      {code, code_bin}
    ]
    |> Enum.reduce(<<>>, fn {off, bin}, acc -> pad(acc, off) <> bin end)
  end

  defp phdr(type, flags, off, size, align),
    do: <<type::little-32, flags::little-32, off::little-64, off::little-64, off::little-64, size::little-64, size::little-64, align::little-64>>

  defp align(n, a), do: div(n + a - 1, a) * a
  defp pad(bin, off) when byte_size(bin) <= off, do: bin <> :binary.copy(<<0>>, off - byte_size(bin))

  # -- aarch64 encodings ---------------------------------------------------------------------------

  @doc false
  # ldr xT, <literal at target>
  def ldr_literal(rt, target, pc), do: 0x58000000 ||| (div(target - pc, 4) &&& 0x7FFFF) <<< 5 ||| rt

  @doc false
  def adr(rd, target, pc) do
    imm = target - pc
    0x10000000 ||| (imm &&& 3) <<< 29 ||| ((imm >>> 2) &&& 0x7FFFF) <<< 5 ||| rd
  end

  @doc false
  def str(rt, rn, off), do: 0xF9000000 ||| div(off, 8) <<< 10 ||| rn <<< 5 ||| rt

  @doc false
  def ldr(rt, rn, off), do: 0xF9400000 ||| div(off, 8) <<< 10 ||| rn <<< 5 ||| rt

  @doc false
  def ret, do: 0xD65F03C0

  # (register 31 is sp in these: stp, ldp, add, ldr, str)
  defp stp_pre(t1, t2, n, imm), do: 0xA9800000 ||| (div(imm, 8) &&& 0x7F) <<< 15 ||| t2 <<< 10 ||| n <<< 5 ||| t1
  defp ldp_post(t1, t2, n, imm), do: 0xA8C00000 ||| (div(imm, 8) &&& 0x7F) <<< 15 ||| t2 <<< 10 ||| n <<< 5 ||| t1
  defp stp(t1, t2, n, imm), do: 0xA9000000 ||| (div(imm, 8) &&& 0x7F) <<< 15 ||| t2 <<< 10 ||| n <<< 5 ||| t1
  defp ldp(t1, t2, n, imm), do: 0xA9400000 ||| (div(imm, 8) &&& 0x7F) <<< 15 ||| t2 <<< 10 ||| n <<< 5 ||| t1
  # mov xD, xM (orr xD, xzr, xM)
  defp mov(d, m), do: 0xAA0003E0 ||| m <<< 16 ||| d
  defp add(d, n, imm), do: 0x91000000 ||| imm <<< 10 ||| n <<< 5 ||| d
  # asr xD, xN, #4: a small-integer term to its number
  defp asr4(d, n), do: 0x9344FC00 ||| n <<< 5 ||| d
  defp movz(d, imm), do: 0xD2800000 ||| imm <<< 5 ||| d
  defp blr16, do: 0xD63F0200
  defp cbz(t, off), do: 0xB4000000 ||| (div(off, 4) &&& 0x7FFFF) <<< 5 ||| t
  defp add_reg(d, n, m), do: 0x8B000000 ||| m <<< 16 ||| n <<< 5 ||| d
  # ldr wT, [xN], #4 and ldr sT, [xN], #4
  defp ldr_w_post4(t, n), do: 0xB8404400 ||| n <<< 5 ||| t
  defp ldr_s_post4(t, n), do: 0xBC404400 ||| n <<< 5 ||| t
  # subs xD, xD, #1
  defp subs1(d), do: 0xF1000400 ||| d <<< 5 ||| d
  defp b_ne(words), do: 0x54000001 ||| (words &&& 0x7FFFF) <<< 5
  defp b(words), do: 0x14000000 ||| (words &&& 0x3FFFFFF)
end
