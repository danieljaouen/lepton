defmodule Lepton.Photon.Theme do
  @moduledoc """
  The classic desktop's colours, light (Windows 95's greys) or dark, by
  role: `:face` (taskbars, menus, frames), the bevels' `:hi`, `:light`,
  `:shadow` and `:dark`, `:text`, `:dim` (greyed text), `:field` (lists
  and text boxes), `:navy` (the selection) and `:sel` (text on it), and
  title bars' `:inactive` and `:inactive_text`.

  The theme in use is the drawing process's (`use/1`): Photon sets it
  from `Lepton.Look` as it starts and whenever the setting changes, so
  the window manager and `Lepton.Photon.Canvas`'s bevels draw in it,
  while other programs drawing with Canvas (Passwords) stay light.
  """

  @light %{
    face: "#c0c0c0",
    hi: "#ffffff",
    light: "#dfdfdf",
    shadow: "#808080",
    dark: "#000000",
    text: "#000000",
    dim: "#808080",
    field: "#ffffff",
    navy: "#000080",
    sel: "#ffffff",
    inactive: "#808080",
    inactive_text: "#dfdfdf"
  }

  @dark %{
    face: "#2d2d30",
    hi: "#5a5a60",
    light: "#3f3f44",
    shadow: "#1a1a1c",
    dark: "#000000",
    text: "#e8e8e8",
    dim: "#8c8c90",
    field: "#1c1c1e",
    navy: "#2f5f9e",
    sel: "#ffffff",
    inactive: "#3f3f44",
    inactive_text: "#a0a0a4"
  }

  @doc "Draw in `theme` (`:light` or `:dark`) from now on, in this process."
  def use(theme) when theme in [:light, :dark], do: Process.put(__MODULE__, theme)

  @doc "The theme this process draws in."
  def current, do: Process.get(__MODULE__, :light)

  @doc "A role's colour (`\"#rrggbb\"`) in the current theme."
  def color(role), do: Map.fetch!(if(current() == :dark, do: @dark, else: @light), role)
end
