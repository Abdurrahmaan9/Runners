defmodule RunnersWeb.CoreComponents do
  @moduledoc """
  Shared UI pieces for the public site.
  """

  use Phoenix.Component

  @doc """
  Renders flash messages.
  """
  attr :flash, :map, required: true
  attr :kind, :atom, values: [:info, :error], required: true

  def flash(assigns) do
    ~H"""
    <div
      :if={msg = Phoenix.Flash.get(@flash, @kind)}
      id={"flash-#{@kind}"}
      role="alert"
      class={[
        "rounded-2xl px-4 py-3 text-sm font-semibold shadow-sm",
        @kind == :info && "bg-peach text-ink",
        @kind == :error && "bg-amber text-white"
      ]}
    >
      {msg}
    </div>
    """
  end
end
