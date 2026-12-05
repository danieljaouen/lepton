defmodule Lepton.RustTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  test "gcc's specs: the app's headers searched last, in what compiling C and C++ preprocesses with" do
    specs = "*asm:\n%{G*}\n\n*cpp_unique_options:\n%{!Q:-D__clang__} %{E|M|MM:%W{o*}}\n\n*cc1:\n%(cc1_cpu)\n"
    assert {:ok, text} = Lepton.Apps.add_include(specs, "/apps/cargo/usr/include")
    assert text == "*asm:\n%{G*}\n\n*cpp_unique_options:\n%{!Q:-D__clang__} %{E|M|MM:%W{o*}} -idirafter /apps/cargo/usr/include\n\n*cc1:\n%(cc1_cpu)\n"
    assert :error = Lepton.Apps.add_include("*asm:\n%{G*}\n", "/x")
  end

  # Inside Lepton: Rust from Alpine (cargo, and through it rustc, gcc and
  # musl-dev), installed as an app; a program built and run, a crate from
  # crates.io, and a build script compiling C (the cc crate). Removed
  # again after (on the live system it's all in memory).
  @tag :native
  @tag :network
  @tag timeout: 1_800_000
  test "Rust inside Lepton: cargo builds and runs a program, with crates and C" do
    installed_here = not Lepton.Apps.installed?("cargo")
    {:ok, %{avail: free}} = Lepton.Sys.statfs(Lepton.Persist.state_dir())

    # Rust and a build need about 1 GB: more than a 2 GB VM's memory has
    # room for beside the rest (mix lepton.qemu --mem 4096 has it).
    if installed_here and free < 1_500_000_000 do
      IO.puts("\n  (Rust not tried: #{div(free, 1_000_000)} MB free, 1500 needed)")
    else
      rust(installed_here)
    end
  end

  defp rust(installed_here) do
    on_exit(fn ->
      if installed_here, do: Lepton.Apps.remove("cargo")
    end)

    if installed_here, do: assert(:ok = Lepton.Apps.Packages.install("cargo"))

    home = tmp_dir("rust-home")
    work = tmp_dir("rust-work")
    run = fn cmd, cwd -> sh(cmd, home: home, cwd: cwd) end

    assert {out, 0} = run.("rustc --version", work)
    assert out =~ "rustc 1."
    assert {out, 0} = run.("cargo --version", work)
    assert out =~ "cargo 1."

    # A new project: built, run, its program run on its own too.
    assert {_, 0} = run.("cargo new --vcs none hello", work)
    dir = Path.join(work, "hello")
    assert {"Hello, world!\n", 0} = run.("cargo run -q", dir)
    assert {"Hello, world!\n", 0} = run.("./target/debug/hello", dir)
    assert {_, 0} = run.("cargo build -q --release", dir)
    assert {"Hello, world!\n", 0} = run.("./target/release/hello", dir)

    # A crate from crates.io, and a build script that compiles C.
    File.write!(Path.join(dir, "Cargo.toml"), """
    [package]
    name = "hello"
    version = "0.1.0"
    edition = "2021"

    [dependencies]
    itoa = "1"

    [build-dependencies]
    cc = "1"
    """)

    File.write!(Path.join(dir, "build.rs"), ~S"""
    fn main() {
        cc::Build::new().file("add.c").compile("add");
    }
    """)

    File.write!(Path.join(dir, "add.c"), ~S"""
    #include <stdint.h>
    int32_t add(int32_t a, int32_t b) { return a + b; }
    """)

    File.write!(Path.join(dir, "src/main.rs"), ~S"""
    extern "C" { fn add(a: i32, b: i32) -> i32; }
    fn main() {
        let mut buf = itoa::Buffer::new();
        println!("{}", buf.format(unsafe { add(40, 2) }));
    }
    """)

    # gcc on its own, as the build script runs it: the C library's headers found.
    assert {_, 0} = run.("app run cargo cc -c add.c -o add.o", dir)
    assert {"42\n", 0} = run.("cargo run -q", dir)
    assert {"42\n", 0} = run.("./target/debug/hello", dir)
  end
end
