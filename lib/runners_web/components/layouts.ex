defmodule RunnersWeb.Layouts do
  @moduledoc """
  Root and page layouts for the public site.
  """

  use RunnersWeb, :html

  embed_templates "layouts/*"

  attr :flash, :map, required: true

  def flash_group(assigns) do
    ~H"""
    <div class="fixed top-4 right-4 z-50 flex w-80 max-w-[calc(100%-2rem)] flex-col gap-2">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />
    </div>
    """
  end
end
