# Host-side entry point (`mix test`). Inside Lepton, `lepton-test` loads the
# same *_test.exs files with its own runner (see Lepton.SelfTest).
exclude = [:network] ++ if(Lepton.Sys.native?(), do: [], else: [:native])
exclude = if Lepton.TestHelpers.dotfiles_repo(), do: exclude, else: [:dotfiles | exclude]
# The documentation sources and generator live in the repository only.
exclude = if File.dir?("docs") and Code.ensure_loaded?(LeptonBuild.Docs), do: exclude, else: [:docs | exclude]
ExUnit.start(exclude: exclude)
# (no app updates from tests: they would download packages)
Application.put_env(:lepton, :app_updates, false)
# An unpacked FFmpeg (no `ffmpeg` app installed): LEPTON_FFMPEG_PREFIX=DIR
# runs the media player's tests that need it.
if dir = System.get_env("LEPTON_FFMPEG_PREFIX"), do: Application.put_env(:lepton, :ffmpeg_prefix, dir)
# Likewise an unpacked Typst: LEPTON_TYPST_PREFIX=DIR.
if dir = System.get_env("LEPTON_TYPST_PREFIX"), do: Application.put_env(:lepton, :typst_prefix, dir)
# And an unpacked SNES app (libretro-bsnes, tcc, musl-dev): LEPTON_SNES_PREFIX=DIR.
if dir = System.get_env("LEPTON_SNES_PREFIX"), do: Application.put_env(:lepton, :snes_prefix, dir)
if dir = System.get_env("LEPTON_IMAGEMAGICK_PREFIX"), do: Application.put_env(:lepton, :imagemagick_prefix, dir)
# An unpacked MuPDF (mupdf-tools), for the Reader: LEPTON_MUPDF_PREFIX=DIR.
if dir = System.get_env("LEPTON_MUPDF_PREFIX"), do: Application.put_env(:lepton, :mupdf_prefix, dir)
# An unpacked Monero, XMRig and qrencode, for the Monero window: LEPTON_MONERO_PREFIX=DIR.
if dir = System.get_env("LEPTON_MONERO_PREFIX"), do: Application.put_env(:lepton, :monero_prefix, dir)
if dir = System.get_env("LEPTON_COMPRESSORS_PREFIX"), do: Application.put_env(:lepton, :compressors_prefix, dir)
# The keyboard and mouse settings at their defaults, not this machine's.
Lepton.TestHelpers.default_keyboard()
# Unpacked espeak-ng and whisper.cpp (the speech and dictation apps):
# LEPTON_SPEECH_PREFIX=DIR, LEPTON_DICTATION_PREFIX=DIR; a Whisper model
# for the dictation test: LEPTON_WHISPER_MODEL=ggml-tiny.bin.
if dir = System.get_env("LEPTON_SPEECH_PREFIX"), do: Application.put_env(:lepton, :speech_prefix, dir)
if dir = System.get_env("LEPTON_DICTATION_PREFIX"), do: Application.put_env(:lepton, :dictation_prefix, dir)
