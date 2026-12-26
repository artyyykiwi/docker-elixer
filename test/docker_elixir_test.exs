defmodule DockerElixirTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Client
  alias DockerElixir.ConfigError
  alias DockerElixir.ContainerExitError
  alias DockerElixir.TransportError
  alias DockerElixir.VersionError

  describe "connect/1" do
    test "asks without a version, and uses the lower of both versions" do
      for {daemon, expected} <- [
            {"1.44", {1, 44}},
            {"1.51", {1, 51}},
            {"1.57", {1, 57}},
            {"1.100", {1, 57}}
          ] do
        host = serve_version(daemon)
        assert {:ok, %Client{api_version: ^expected}} = DockerElixir.connect(host: host)
        assert_request("GET", "/_ping")
      end
    end

    test "refuses a daemon that is too old" do
      assert {:error, %VersionError{version: "1.9", required: "1.44"} = error} =
               DockerElixir.connect(host: serve_version("1.9"))

      assert Exception.message(error) ==
               "the daemon only supports Docker API 1.9, docker_elixir needs 1.44 to 1.57"
    end

    test "refuses a server that does not say its version" do
      assert {:error, %ConfigError{message: "the server did not send" <> _}} =
               DockerElixir.connect(host: host({200, "OK"}))

      assert {:error, %ConfigError{message: "the server sent an inv" <> _}} =
               DockerElixir.connect(host: serve_version("x"))
    end

    test "sends no request with an explicit version" do
      host = "unix:///nope.sock"

      assert {:ok, %Client{api_version: {1, 50}}} =
               DockerElixir.connect(host: host, api_version: "1.50")

      assert {:error, %VersionError{}} = DockerElixir.connect(host: host, api_version: "1.43")
      assert {:error, %VersionError{}} = DockerElixir.connect(host: host, api_version: "1.58")
      assert {:error, %ConfigError{}} = DockerElixir.connect(host: host, api_version: "latest")
    end

    test "keeps the timeouts" do
      opts = [
        host: "tcp://h",
        api_version: "1.50",
        connect_timeout: 1,
        receive_timeout: :infinity
      ]

      assert %Client{connect_timeout: 1, receive_timeout: :infinity} = DockerElixir.connect!(opts)
    end

    test "raises for options that make no sense" do
      assert_raise NimbleOptions.ValidationError, fn -> DockerElixir.connect(hots: "tcp://h") end
      assert_raise ArgumentError, fn -> DockerElixir.connect(host: "tcp://h", context: "c") end
      assert_raise TransportError, fn -> DockerElixir.connect!(host: "unix:///nope.sock") end
    end
  end

  describe "run/3" do
    @config %{"Image" => "alpine", "Cmd" => ["ls"]}
    @created {201, %{"Id" => "abc", "Warnings" => []}}
    @deleted {204, ""}
    @multiplexed [{"Content-Type", "application/vnd.docker.multiplexed-stream"}]
    @no_image {404, %{"message" => "No such image: alpine:latest"}}
    @started {204, ""}

    test "creates, starts, reads, waits and deletes" do
      logs = {200, @multiplexed, frame(1, "o") <> frame(2, "e") <> frame(1, "ut")}
      client = serve([@created, @started, logs, {200, %{"StatusCode" => 0}}, @deleted])

      assert DockerElixir.run(client, @config, name: "job") ==
               {:ok, %{stderr: "e", stdout: "out"}}

      assert_request("POST", "/v1.57/containers/create", query: [{"name", "job"}], body: @config)
      assert_request("POST", "/v1.57/containers/abc/start")

      assert_request("GET", "/v1.57/containers/abc/logs",
        query: [{"follow", "true"}, {"stderr", "true"}, {"stdout", "true"}]
      )

      assert_request("POST", "/v1.57/containers/abc/wait")
      assert_request("DELETE", "/v1.57/containers/abc", query: [{"force", "true"}, {"v", "true"}])
    end

    test "pulls the image only if it is missing" do
      client =
        serve([
          @no_image,
          {200, ""},
          @created,
          @started,
          {200, @multiplexed, ""},
          {200, %{"StatusCode" => 0}},
          @deleted
        ])

      auth = %{"identitytoken" => "t"}
      opts = [auth: auth, platform: "linux/arm64"]
      assert DockerElixir.run!(client, @config, opts) == %{stderr: "", stdout: ""}

      platform = {"platform", "linux/arm64"}
      assert_request("POST", "/v1.57/containers/create", query: [platform], body: @config)

      assert_request("POST", "/v1.57/images/create",
        query: [{"fromImage", "alpine"}, {"tag", "latest"}, platform],
        headers: [{"x-registry-auth", Base.url_encode64(JSON.encode!(auth))}]
      )

      assert_request("POST", "/v1.57/containers/create", query: [platform], body: @config)
    end

    test "returns the output of a container that fails" do
      logs = {200, @multiplexed, frame(2, "oops")}
      responses = [@created, @started, logs, {200, %{"StatusCode" => 3}}, @deleted]
      client = serve(responses ++ responses)

      assert DockerElixir.run(client, @config) ==
               {:error, %ContainerExitError{exit_code: 3, stderr: "oops", stdout: ""}}

      assert_raise ContainerExitError, "container exited with code 3", fn ->
        DockerElixir.run!(client, @config)
      end
    end

    test "deletes the container when something fails" do
      broken = {500, %{"message" => "broken"}}
      error = {:error, %APIError{message: "broken", reason: :server_error, status: 500}}
      logs = {200, @multiplexed, ""}

      for failing <- [[broken], [@started, broken], [@started, logs, broken]] do
        client = serve([@created] ++ failing ++ [@deleted])
        assert DockerElixir.run(client, @config) == error
        for _request <- [:create | failing], do: assert_receive({:fake_daemon, {:request, _}})

        assert_request("DELETE", "/v1.57/containers/abc",
          query: [{"force", "true"}, {"v", "true"}]
        )
      end
    end

    test "reports a container that could not be created, pulled or deleted" do
      broken = {500, %{"message" => "broken"}}
      done = [@created, @started, {200, @multiplexed, ""}, {200, %{"StatusCode" => 0}}]
      client = serve([broken, @no_image, broken] ++ done ++ [broken])

      for _attempt <- 1..3 do
        assert {:error, %APIError{message: "broken"}} = DockerElixir.run(client, @config)
      end
    end

    test "does not let the daemon delete the container too early" do
      logs = {200, @multiplexed, ""}
      client = serve([@created, @started, logs, {200, %{"StatusCode" => 0}}, @deleted])
      config = Map.put(@config, "HostConfig", %{"AutoRemove" => true, "Memory" => 1})

      assert {:ok, _output} = DockerElixir.run(client, config)

      assert_request("POST", "/v1.57/containers/create",
        body: Map.put(@config, "HostConfig", %{"AutoRemove" => false, "Memory" => 1})
      )
    end
  end

  test "a client does not show its TLS options" do
    client = %Client{
      api_version: {1, 57},
      endpoint: {:tls, "h", 2376},
      tls: [keyfile: "secret.pem"]
    }

    refute inspect(client) =~ "secret"
  end

  defp serve_version(version), do: host({200, [{"Api-Version", version}], "OK"})

  defp host(response),
    do: response |> serve() |> Map.fetch!(:endpoint) |> Client.format_endpoint()
end
