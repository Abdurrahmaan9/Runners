defmodule RunnersWeb.ErrorJSON do
  @moduledoc """
  Standard error envelope: `%{error: %{code: ..., message: ...}}`.
  """

  def error(%{changeset: changeset}) do
    render("error.json", %{changeset: changeset})
  end

  def error(%{code: code, message: message}) do
    render("error.json", %{code: code, message: message})
  end

  def render("error.json", %{changeset: changeset}) do
    %{
      error: %{
        code: "VALIDATION_ERROR",
        message: "Request payload is invalid",
        details: field_errors(changeset)
      }
    }
  end

  def render("error.json", %{code: code, message: message}) do
    %{error: %{code: code, message: message}}
  end

  def render("401.json", _assigns) do
    %{error: %{code: "UNAUTHORIZED", message: "Authentication required"}}
  end

  def render("404.json", _assigns) do
    %{error: %{code: "NOT_FOUND", message: "Resource does not exist"}}
  end

  def render("500.json", _assigns) do
    %{error: %{code: "INTERNAL_ERROR", message: "Internal server error"}}
  end

  def render(template, _assigns) do
    %{
      error: %{
        code: "INTERNAL_ERROR",
        message: Phoenix.Controller.status_message_from_template(template)
      }
    }
  end

  defp field_errors(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> remap_location_errors()
  end

  defp remap_location_errors(errors) do
    errors
    |> move_location_error(:pickup_lat, :pickup_location)
    |> move_location_error(:pickup_lng, :pickup_location)
    |> move_location_error(:dropoff_lat, :dropoff_location)
    |> move_location_error(:dropoff_lng, :dropoff_location)
    |> move_location_error(:current_lat, :current_location)
    |> move_location_error(:current_lng, :current_location)
  end

  defp move_location_error(errors, from, to) do
    case Map.pop(errors, from) do
      {nil, errors} ->
        errors

      {messages, errors} ->
        Map.update(errors, to, messages, &Enum.uniq(&1 ++ messages))
    end
  end
end
