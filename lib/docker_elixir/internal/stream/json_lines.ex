defmodule DockerElixir.Stream.JSONLines do
  @moduledoc false

  # Progress messages, events and stats: one JSON object per line. JSON strings cannot hold a raw line break, so
  # splitting on them is safe.

  @behaviour DockerElixir.Stream.Decoder

  alias DockerElixir.APIError

  @impl true
  def new, do: []

  @impl true
  def decode(buffer, chunk) do
    case :binary.split(chunk, "\n", [:global]) do
      [partial_line] ->
        {:ok, [], [buffer, partial_line]}

      [first_line | lines] ->
        {lines, [partial_line]} = Enum.split(lines, -1)
        decode_lines([IO.iodata_to_binary([buffer, first_line]) | lines], partial_line, [])
    end
  end

  @impl true
  def finish(buffer) do
    case decode_lines([IO.iodata_to_binary(buffer)], "", []) do
      {:ok, messages, _buffer} -> {:ok, messages}
      {:error, %APIError{} = error, _messages} -> {:error, error}
    end
  end

  defp decode_lines([], partial_line, messages), do: {:ok, Enum.reverse(messages), [partial_line]}

  defp decode_lines([line | lines], partial_line, messages) do
    case decode_line(String.trim(line)) do
      :blank -> decode_lines(lines, partial_line, messages)
      {:ok, message} -> decode_lines(lines, partial_line, [message | messages])
      {:error, error} -> {:error, error, Enum.reverse(messages)}
    end
  end

  defp decode_line(""), do: :blank

  defp decode_line(line) do
    case JSON.decode(line) do
      {:ok, message} ->
        check_message(message)

      {:error, _reason} ->
        {:error, APIError.from_stream("the daemon sent a message that is not valid JSON")}
    end
  end

  # Pulls, pushes and builds can fail after the 200 status was sent. Then the failure is a message like any other.
  defp check_message(%{"errorDetail" => %{"message" => message}}) when is_binary(message) do
    {:error, APIError.from_stream(message)}
  end

  defp check_message(%{"error" => message}) when is_binary(message),
    do: {:error, APIError.from_stream(message)}

  defp check_message(message), do: {:ok, message}
end
