defmodule DockerElixir.Stream.Chunks do
  @moduledoc false

  # Passes binary data through, for archives.

  @behaviour DockerElixir.Stream.Decoder

  @impl true
  def new, do: nil

  @impl true
  def decode(state, chunk), do: {:ok, [chunk], state}

  @impl true
  def finish(_state), do: {:ok, []}
end
