defmodule DockerElixir.Stream.Frames do
  @moduledoc false

  # Output of a container without a TTY: frames of <<type, 0, 0, 0, size::32, payload::binary-size(size)>>.

  @behaviour DockerElixir.Stream.Decoder

  alias DockerElixir.APIError

  @impl true
  def new, do: ""

  @impl true
  def decode(buffer, chunk), do: split_frames(buffer <> chunk, [])

  @impl true
  def finish(""), do: {:ok, []}
  def finish(_partial_frame), do: {:error, :truncated}

  # Not in the API spec: the daemon uses type 3 to report its own errors inside the stream (see moby's stdcopy).
  defp split_frames(<<3, _::24, size::32, message::binary-size(size), _rest::binary>>, frames) do
    {:error, APIError.from_stream(message), Enum.reverse(frames)}
  end

  defp split_frames(<<type, _::24, size::32, payload::binary-size(size), rest::binary>>, frames)
       when type in 0..2 do
    split_frames(rest, prepend_frame(type, payload, frames))
  end

  defp split_frames(<<type, _::binary>>, frames) when type > 3 do
    {:error, APIError.from_stream("unknown stream type #{type} in the output"),
     Enum.reverse(frames)}
  end

  defp split_frames(partial_frame, frames), do: {:ok, Enum.reverse(frames), partial_frame}

  defp prepend_frame(_type, "", frames), do: frames
  defp prepend_frame(0, payload, frames), do: [{:stdin, payload} | frames]
  defp prepend_frame(1, payload, frames), do: [{:stdout, payload} | frames]
  defp prepend_frame(2, payload, frames), do: [{:stderr, payload} | frames]
end
