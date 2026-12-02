defmodule Lepton.GPUTest do
  use ExUnit.Case
  import Lepton.TestHelpers

  alias Lepton.GPU

  test "the GPU's render node: the Asahi driver's, with its device number" do
    sys = tmp_dir("drm")

    node = fn name, driver, dev ->
      d = Path.join(sys, name)
      File.mkdir_p!(Path.join(d, "device"))
      File.mkdir_p!(Path.join(sys, "drivers/" <> driver))
      File.ln_s!(Path.join(sys, "drivers/" <> driver), Path.join(d, "device/driver"))
      File.write!(Path.join(d, "dev"), dev <> "\n")
    end

    # A VM's virtio-gpu has one too: not offered (programs there draw with the CPU).
    node.("renderD128", "virtio_gpu", "226:128")
    assert GPU.render_node(sys) == nil
    node.("renderD129", "asahi", "226:129")
    node.("card0", "appledrm", "226:0")
    assert GPU.render_node(sys) == %{path: "/dev/dri/renderD129", dev: GPU.makedev(226, 129), driver: "asahi"}
    assert GPU.makedev(226, 129) == 226 * 256 + 129
    assert GPU.render_node(Path.join(sys, "none")) == nil
  end

  test "what Photon takes from a GPU: AR24 and XR24, linear, the frame inside its buffer" do
    assert GPU.format_table() == <<0x34325241::little-32, 0::32, 0::64, 0x34325258::little-32, 0::32, 0::64>>
    assert GPU.check(0x34325258, 0, 64, 32, 0, 256, 65_536) == :ok
    assert {4, _} = GPU.check(0x34325258, 0x0100000000000001, 64, 32, 0, 256, 65_536)
    assert {4, "format NV12" <> _} = GPU.check(0x3231564E, 0, 64, 32, 0, 256, 65_536)
    assert {5, _} = GPU.check(0x34325258, 0, 0, 32, 0, 256, 65_536)
    assert {6, _} = GPU.check(0x34325258, 0, 64, 32, 0, 128, 65_536)
    assert {6, _} = GPU.check(0x34325258, 0, 64, 300, 0, 256, 65_536)
    assert {6, _} = GPU.check(0x34325258, 0, 64, 32, 0, 256, nil)
  end

  test "programs draw with the GPU once the mesa app is in: Mesa's paths, no software rendering" do
    mesa = tmp_dir("mesaapp")
    File.write!(Path.join(mesa, ".lepton-app"), "")
    env = %{"LD_LIBRARY_PATH" => "/apps/firefox/usr/lib", "LIBGL_ALWAYS_SOFTWARE" => "1", "XDG_DATA_DIRS" => "/apps/firefox/usr/share"}
    gpu = %{path: "/dev/dri/renderD128", dev: 1, driver: "asahi"}

    got = Lepton.Apps.gpu_env(env, "/apps/firefox", gpu, mesa)
    refute Map.has_key?(got, "LIBGL_ALWAYS_SOFTWARE")
    assert got["LD_LIBRARY_PATH"] == "/apps/firefox/usr/lib:#{mesa}/usr/lib:#{mesa}/lib"
    assert got["LIBGL_DRIVERS_PATH"] == Path.join(mesa, "usr/lib/dri")
    assert got["GBM_BACKENDS_PATH"] == Path.join(mesa, "usr/lib/gbm")
    assert got["VK_DRIVER_FILES"] == Path.join(mesa, "usr/share/vulkan/icd.d/lepton_asahi.json")
    assert got["XDG_DATA_DIRS"] == "/apps/firefox/usr/share:#{mesa}/usr/share"

    # No GPU (a VM), or no Mesa: as before, software rendering.
    assert Lepton.Apps.gpu_env(env, "/apps/firefox", nil, mesa) == env
    assert Lepton.Apps.gpu_env(env, "/apps/firefox", gpu, tmp_dir("nomesa")) == env
    # Mesa's own commands: its libraries once.
    assert Lepton.Apps.gpu_env(%{"LD_LIBRARY_PATH" => "#{mesa}/usr/lib"}, mesa, gpu, mesa)["LD_LIBRARY_PATH"] == "#{mesa}/usr/lib"
  end

  test "the mesa app: its packages, and eglinfo, vulkaninfo and vkcube as commands" do
    app = Lepton.Apps.get("mesa")
    assert "mesa-vulkan-asahi" in app.packages and "mesa-dri-gallium" in app.packages
    assert app.commands == ~w(eglinfo vulkaninfo vkcube)
  end
end
