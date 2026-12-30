defmodule RunnersWeb.ErrorHTML do
  @moduledoc """
  HTML error pages for the public site.
  """

  use RunnersWeb, :html

  def render(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end
end
