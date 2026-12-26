defmodule DockerElixir.Stream.JSONLinesTest do
  use ExUnit.Case, async: true

  alias DockerElixir.APIError
  alias DockerElixir.Stream.JSONLines

  test "decodes several messages in one chunk, with either line ending" do
    assert {:ok, [%{"a" => 1}, %{"b" => 2}], state} =
             JSONLines.decode(JSONLines.new(), ~s({"a":1}\r\n\n{"b":2}\n))

    assert JSONLines.finish(state) == {:ok, []}
  end

  test "decodes messages that are split at any byte" do
    input = ~s({"status":"téléchargé\\n"}\r\n{"id":"2"}\n)

    for position <- 0..byte_size(input) do
      {first, second} = :erlang.split_binary(input, position)
      assert {:ok, items, state} = JSONLines.decode(JSONLines.new(), first)
      assert {:ok, more_items, state} = JSONLines.decode(state, second)
      assert items ++ more_items == [%{"status" => "téléchargé\n"}, %{"id" => "2"}]
      assert JSONLines.finish(state) == {:ok, []}
    end
  end

  test "decodes a last message without a line break" do
    assert {:ok, [], state} = JSONLines.decode(JSONLines.new(), ~s({"a":1}))
    assert JSONLines.finish(state) == {:ok, [%{"a" => 1}]}
  end

  test "accepts empty input" do
    assert {:ok, [], state} = JSONLines.decode(JSONLines.new(), "")
    assert JSONLines.finish(state) == {:ok, []}
  end

  test "turns errorDetail into an exception, after the messages before it" do
    chunk =
      ~s({"status":"Pulling"}\n{"errorDetail":{"message":"no space left"},"error":"no space left"}\n{"a":1}\n)

    assert JSONLines.decode(JSONLines.new(), chunk) ==
             {:error, %APIError{message: "no space left", reason: :stream_failed},
              [%{"status" => "Pulling"}]}
  end

  test "understands errors of old daemons, and errors without a line break" do
    {:ok, [], state} = JSONLines.decode(JSONLines.new(), ~s({"error":"denied"}))

    assert JSONLines.finish(state) ==
             {:error, %APIError{message: "denied", reason: :stream_failed}}
  end

  test "rejects invalid JSON" do
    assert {:error, %APIError{reason: :stream_failed}, []} =
             JSONLines.decode(JSONLines.new(), "oops\n")
  end
end
