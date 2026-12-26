defmodule DockerElixir.SystemTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.System
  alias DockerElixir.TransportError
  alias DockerElixir.VersionError

  @server_error {500, %{"message" => "broken"}}

  test "ping/1 returns the headers that describe the daemon" do
    client =
      serve([
        {200, [{"Api-Version", "1.57"}, {"Swarm", "inactive"}, {"Other", "x"}], "OK"},
        @server_error
      ])

    assert System.ping(client) == {:ok, %{"Api-Version" => "1.57", "Swarm" => "inactive"}}
    assert_request("GET", "/v1.57/_ping")
    assert_raise APIError, "broken", fn -> System.ping!(client) end
  end

  test "version/1 returns the versions" do
    client = serve([{200, %{"Version" => "29.0.0"}}, @server_error])

    assert System.version(client) == {:ok, %{"Version" => "29.0.0"}}
    assert_request("GET", "/v1.57/version")
    assert_raise APIError, "broken", fn -> System.version!(client) end
  end

  test "info/1 returns system-wide information" do
    client = serve([{200, %{"NCPU" => 4}}, @server_error])

    assert System.info(client) == {:ok, %{"NCPU" => 4}}
    assert_request("GET", "/v1.57/info")

    assert System.info(client) ==
             {:error, %APIError{message: "broken", reason: :server_error, status: 500}}
  end

  test "auth/2 checks credentials" do
    auth = %{"username" => "jane", "password" => "secret"}

    client =
      serve([{200, %{"Status" => "Login Succeeded"}}, {204, ""}, {401, %{"message" => "denied"}}])

    assert System.auth(client, auth) == {:ok, %{"Status" => "Login Succeeded"}}
    assert_request("POST", "/v1.57/auth", body: auth)
    assert System.auth!(client, auth) == %{}

    assert System.auth(client, auth) ==
             {:error, %APIError{message: "denied", reason: :unauthorized, status: 401}}
  end

  test "data_usage/2 returns disk usage" do
    client = serve([{200, %{"ImageUsage" => %{}}}, @server_error])

    assert System.data_usage(client, types: [:image, :build_cache], verbose: true) ==
             {:ok, %{"ImageUsage" => %{}}}

    assert_request("GET", "/v1.57/system/df",
      query: [{"type", "image"}, {"type", "build-cache"}, {"verbose", "true"}]
    )

    assert_raise APIError, "broken", fn -> System.data_usage!(client) end
  end

  test "data_usage/2 does not send options that the daemon would ignore" do
    client = serve([], api_version: {1, 51})
    message = "the :verbose option needs Docker API 1.52, but this client uses 1.51"

    assert System.data_usage(client, verbose: true) ==
             {:error, %VersionError{message: message, required: "1.52", version: "1.51"}}
  end

  describe "stream_events!/2" do
    test "decodes events and closes the connection when the reader stops" do
      events = [~s({"Action":"start"}\n{"Act), ~s(ion":"die"}\n), ~s({"Action":"destroy"}\n)]
      client = serve({:hang, 200, [], events})
      since = ~U[2026-01-02 03:04:05.000600Z]

      stream =
        System.stream_events!(client,
          filters: [type: "container", event: [:start, :die]],
          since: since,
          until: 9
        )

      assert Enum.take(stream, 2) == [%{"Action" => "start"}, %{"Action" => "die"}]

      assert_request("GET", "/v1.57/events",
        query: [
          {"since", "1767323045.000600"},
          {"until", "9"},
          {"filters", ~s({"event":["start","die"],"type":["container"]})}
        ]
      )

      assert assert_closed()
    end

    test "connects only when it is enumerated, and raises then" do
      client = serve([{400, %{"message" => "invalid filter"}}])
      stream = System.stream_events!(client)
      refute_received {:fake_daemon, _message}

      assert_raise APIError, "invalid filter", fn -> Enum.to_list(stream) end

      assert_raise TransportError, fn ->
        Enum.to_list(System.stream_events!(%{client | endpoint: {:unix, "/nope"}}))
      end
    end

    test "rejects misspelled options and invalid values" do
      client = serve([])

      assert_raise NimbleOptions.ValidationError, fn ->
        System.stream_events!(client, filter: [])
      end

      assert_raise NimbleOptions.ValidationError, fn ->
        System.stream_events!(client, filters: "all")
      end

      assert_raise NimbleOptions.ValidationError, fn ->
        System.stream_events!(client, filters: [type: %{}])
      end

      assert_raise NimbleOptions.ValidationError, fn ->
        System.stream_events!(client, since: "yesterday")
      end
    end
  end
end
