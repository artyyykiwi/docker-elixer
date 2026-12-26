defmodule DockerElixir.Stream.Decoder do
  @moduledoc false

  # Turns the chunks of a response into items. Chunk boundaries are arbitrary, so a decoder keeps what is incomplete.

  @type state :: term
  @type t :: {module, state}

  @callback new :: state

  @doc "Decodes one chunk. On failure, the items that came before it are still returned."
  @callback decode(state, chunk :: binary) ::
              {:ok, items :: list, state} | {:error, Exception.t(), items :: list}

  @doc "Handles the end of the response, with whatever is left over."
  @callback finish(state) :: {:ok, items :: list} | {:error, Exception.t() | :truncated}

  @spec new(module) :: t
  def new(module), do: {module, module.new()}

  @spec decode(t, binary) :: {:ok, list, t} | {:error, Exception.t(), list}
  def decode({module, state}, chunk) do
    with {:ok, items, state} <- module.decode(state, chunk), do: {:ok, items, {module, state}}
  end

  @spec finish(t) :: {:ok, list} | {:error, Exception.t() | :truncated}
  def finish({module, state}), do: module.finish(state)
end
