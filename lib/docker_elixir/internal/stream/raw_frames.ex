defmodule DockerElixir.Stream.RawFrames do
  @moduledoc false

  # Output of a container with a TTY. The terminal merges both streams, so everything counts as stdout.

  @behaviour DockerElixir.Stream.Decoder

  @impl true
  def new, do: nil

  @impl true
  def decode(state, chunk), do: {:ok, [{:stdout, chunk}], state}

  @impl true
  def finish(_state), do: {:ok, []}
end
