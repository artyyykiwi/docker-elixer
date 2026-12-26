defmodule DockerElixir.Stream.FramesTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon, only: [frame: 2]

  alias DockerElixir.APIError
  alias DockerElixir.Stream.Frames

  test "decodes several frames in one chunk" do
    chunk = frame(1, "out") <> frame(2, "err") <> frame(0, "in")

    assert Frames.decode(Frames.new(), chunk) ==
             {:ok, [stdout: "out", stderr: "err", stdin: "in"], ""}
  end

  test "decodes frames that are split at any byte" do
    input = frame(1, "hello\n") <> frame(2, <<0, 1, 2, 255>>)

    for position <- 0..byte_size(input) do
      {first, second} = :erlang.split_binary(input, position)
      assert {:ok, items, state} = Frames.decode(Frames.new(), first)
      assert {:ok, more_items, state} = Frames.decode(state, second)
      assert items ++ more_items == [stdout: "hello\n", stderr: <<0, 1, 2, 255>>]
      assert Frames.finish(state) == {:ok, []}
    end
  end

  test "skips empty payloads and empty chunks" do
    assert Frames.decode(Frames.new(), frame(1, "") <> frame(1, "a")) == {:ok, [stdout: "a"], ""}
    assert Frames.decode(Frames.new(), "") == {:ok, [], ""}
  end

  test "reports a stream that ends inside a frame" do
    {:ok, [], state} = Frames.decode(Frames.new(), binary_part(frame(1, "hello"), 0, 10))
    assert Frames.finish(state) == {:error, :truncated}
  end

  test "turns an error of the daemon into an exception, after the frames before it" do
    chunk = frame(1, "out") <> frame(3, "error grabbing logs\n") <> frame(1, "never")

    assert Frames.decode(Frames.new(), chunk) ==
             {:error, %APIError{message: "error grabbing logs", reason: :stream_failed},
              [stdout: "out"]}
  end

  test "rejects data that is not multiplexed" do
    assert {:error, %APIError{message: "unknown stream type 104 in the output"}, []} =
             Frames.decode(Frames.new(), "hello")
  end
end
