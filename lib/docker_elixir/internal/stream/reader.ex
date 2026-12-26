defmodule DockerElixir.Stream.Reader do
  @moduledoc false

  # Reads decoded items from an open connection.

  alias DockerElixir.Stream.Decoder
  alias DockerElixir.Transport

  defstruct [:decoder, :error, :timeout, :transport]

  @type t :: %__MODULE__{
          decoder: Decoder.t(),
          error: Exception.t() | nil,
          timeout: timeout,
          transport: Transport.t()
        }

  @doc "Waits for the next items. There is always at least one."
  @spec next(t, timeout) :: {:ok, [term, ...], t} | :done | {:error, Exception.t()}
  def next(%__MODULE__{error: nil} = reader, timeout) do
    case Transport.read(reader.transport, timeout) do
      {:ok, chunk, transport} -> decode(%{reader | transport: transport}, chunk, timeout)
      {:done, transport} -> finish(%{reader | transport: transport})
      {:error, error} -> {:error, error}
    end
  end

  def next(%__MODULE__{error: error}, _timeout), do: {:error, error}

  @doc "Reads until the end and closes the connection."
  @spec collect(t) :: {:ok, list} | {:error, Exception.t()}
  def collect(%__MODULE__{} = reader) do
    collect(reader, [])
  after
    close(reader)
  end

  @doc "Builds a stream from a function that opens the connection. It closes when the stream ends for any reason."
  @spec stream!((-> t)) :: Enumerable.t()
  def stream!(open) do
    Stream.resource(open, &next_for_stream!/1, &close/1)
  end

  @spec close(t) :: :ok
  def close(%__MODULE__{transport: transport}), do: Transport.close(transport)

  defp decode(reader, chunk, timeout) do
    case Decoder.decode(reader.decoder, chunk) do
      {:ok, [], decoder} -> next(%{reader | decoder: decoder}, timeout)
      {:ok, items, decoder} -> {:ok, items, %{reader | decoder: decoder}}
      {:error, error, []} -> {:error, error}
      {:error, error, items} -> {:ok, items, %{reader | error: error}}
    end
  end

  defp finish(reader) do
    case Decoder.finish(reader.decoder) do
      {:ok, []} -> :done
      {:ok, items} -> {:ok, items, %{reader | decoder: Decoder.new(elem(reader.decoder, 0))}}
      {:error, :truncated} -> {:error, truncated_error(reader)}
      {:error, error} -> {:error, error}
    end
  end

  defp truncated_error(reader) do
    Transport.protocol_error(
      reader.transport,
      :closed,
      "the connection closed in the middle of a message"
    )
  end

  defp collect(reader, batches) do
    case next(reader, reader.timeout) do
      {:ok, items, reader} -> collect(reader, [items | batches])
      :done -> {:ok, batches |> Enum.reverse() |> Enum.concat()}
      {:error, error} -> {:error, error}
    end
  end

  defp next_for_stream!(reader) do
    case next(reader, reader.timeout) do
      {:ok, items, reader} -> {items, reader}
      :done -> {:halt, reader}
      {:error, error} -> raise error
    end
  end
end
