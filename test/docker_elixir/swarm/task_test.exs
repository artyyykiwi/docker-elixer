defmodule DockerElixir.TaskTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Task

  @multiplexed [{"Content-Type", "application/vnd.docker.multiplexed-stream"}]
  @not_found {404, %{"message" => "task abc not found"}}

  test "list/2" do
    client = serve([{200, [%{"ID" => "a"}]}, @not_found])

    assert Task.list(client, filters: %{"desired-state" => "running"}) == {:ok, [%{"ID" => "a"}]}
    assert_request("GET", "/v1.57/tasks", query: [{"filters", ~s({"desired-state":["running"]})}])
    assert_raise APIError, fn -> Task.list!(client) end
  end

  test "inspect/2" do
    client = serve([{200, %{"ID" => "a"}}, @not_found])

    assert Task.inspect(client, "abc") == {:ok, %{"ID" => "a"}}
    assert_request("GET", "/v1.57/tasks/abc")
    assert_raise APIError, fn -> Task.inspect!(client, "abc") end
  end

  test "logs/3" do
    client = serve([{200, @multiplexed, frame(2, "a")}, @not_found])

    assert Task.logs(client, "abc", stdout: false) == {:ok, [stderr: "a"]}

    assert_request("GET", "/v1.57/tasks/abc/logs",
      query: [{"stderr", "true"}, {"stdout", "false"}]
    )

    assert_raise APIError, fn -> Task.logs!(client, "abc") end
  end

  test "stream_logs!/3" do
    client = serve([{200, @multiplexed, frame(1, "a")}, @not_found])

    assert client |> Task.stream_logs!("abc", details: true) |> Enum.to_list() == [stdout: "a"]

    assert_request("GET", "/v1.57/tasks/abc/logs",
      query: [{"details", "true"}, {"stderr", "true"}, {"stdout", "true"}]
    )

    assert_raise APIError, fn -> client |> Task.stream_logs!("abc") |> Stream.run() end
  end
end
