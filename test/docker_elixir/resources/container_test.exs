defmodule DockerElixir.ContainerTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Container
  alias DockerElixir.Session
  alias DockerElixir.TransportError

  @not_found {404, %{"message" => "No such container: web"}}
  @not_found_error %APIError{message: "No such container: web", reason: :not_found, status: 404}
  @multiplexed [{"Content-Type", "application/vnd.docker.multiplexed-stream"}]
  @raw [{"Content-Type", "application/vnd.docker.raw-stream"}]

  test "list/2" do
    client = serve([{200, [%{"Id" => "a"}]}, {500, %{"message" => "broken"}}])

    opts = [
      all: true,
      limit: 3,
      size: false,
      filters: [status: ["created", :exited], label: "a=b"]
    ]

    assert Container.list(client, opts) == {:ok, [%{"Id" => "a"}]}

    assert_request("GET", "/v1.57/containers/json",
      query: [
        {"all", "true"},
        {"limit", "3"},
        {"size", "false"},
        {"filters", ~s({"label":["a=b"],"status":["created","exited"]})}
      ]
    )

    assert_raise APIError, "broken", fn -> Container.list!(client) end
    assert_request("GET", "/v1.57/containers/json")
  end

  test "create/3" do
    config = %{"Image" => "alpine", "HostConfig" => %{"Memory" => 1}}
    client = serve([{201, %{"Id" => "abc", "Warnings" => []}}, @not_found])

    assert Container.create(client, config, name: "web", platform: "linux/arm64") ==
             {:ok, %{"Id" => "abc", "Warnings" => []}}

    assert_request("POST", "/v1.57/containers/create",
      query: [{"name", "web"}, {"platform", "linux/arm64"}],
      body: config,
      headers: [{"content-type", "application/json"}]
    )

    assert_raise APIError, fn -> Container.create!(client, config) end
  end

  test "inspect/3" do
    client = serve([{200, %{"Id" => "abc"}}, @not_found])

    assert Container.inspect(client, "web", size: true) == {:ok, %{"Id" => "abc"}}
    assert_request("GET", "/v1.57/containers/web/json", query: [{"size", "true"}])
    assert Container.inspect(client, "web") == {:error, @not_found_error}
  end

  test "top/3" do
    client = serve([{200, %{"Titles" => ["PID"], "Processes" => [["1"]]}}, @not_found])

    assert Container.top(client, "web", ps_args: "aux") ==
             {:ok, %{"Titles" => ["PID"], "Processes" => [["1"]]}}

    assert_request("GET", "/v1.57/containers/web/top", query: [{"ps_args", "aux"}])
    assert_raise APIError, fn -> Container.top!(client, "web") end
  end

  describe "logs/3" do
    test "returns the frames of both streams" do
      body = frame(1, "out\n") <> frame(2, "err\n")
      client = serve([{200, @multiplexed, body}, @not_found])

      assert Container.logs(client, "web", tail: 5, since: 10, until: 20, timestamps: true) ==
               {:ok, [stdout: "out\n", stderr: "err\n"]}

      assert_request("GET", "/v1.57/containers/web/logs",
        query: [
          {"since", "10"},
          {"stderr", "true"},
          {"stdout", "true"},
          {"tail", "5"},
          {"timestamps", "true"},
          {"until", "20"}
        ]
      )

      assert Container.logs(client, "web") == {:error, @not_found_error}
    end

    test "returns the raw output of a terminal" do
      client = serve({200, @raw, "$ ls\r\n"})
      assert Container.logs!(client, "web", tail: :all) == [stdout: "$ ls\r\n"]
    end

    test "reports errors and disconnects inside the output" do
      client =
        serve([
          {200, @multiplexed, frame(1, "a") <> frame(3, "driver failed")},
          {200, @multiplexed, <<1, 0, 0, 0, 0, 0, 0, 9, "cut">>},
          {200, [{"Content-Type", "text/html"}], "<html>"}
        ])

      assert Container.logs(client, "web") ==
               {:error, %APIError{message: "driver failed", reason: :stream_failed}}

      assert {:error, %TransportError{reason: :closed}} = Container.logs(client, "web")

      assert {:error, %TransportError{reason: {:unexpected_content_type, "text/html"}}} =
               Container.logs(client, "web")
    end

    test "needs a stream to read" do
      assert_raise ArgumentError, fn ->
        Container.logs(serve([]), "web", stdout: false, stderr: false)
      end
    end
  end

  describe "stream_logs!/3" do
    test "follows the output and closes the connection when the reader stops" do
      <<first::binary-size(3), second::binary>> = frame(1, "one") <> frame(2, "two")
      client = serve({:hang, 200, @multiplexed, [first, second, frame(1, "three")]})

      assert client |> Container.stream_logs!("web", follow: true, stderr: false) |> Enum.take(2) ==
               [stdout: "one", stderr: "two"]

      assert_request("GET", "/v1.57/containers/web/logs",
        query: [{"follow", "true"}, {"stderr", "false"}, {"stdout", "true"}]
      )

      assert assert_closed()
    end

    test "waits longer than the client when following" do
      respond = fn socket, _request ->
        head = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.docker.raw-stream\r\n\r\n"
        :ok = :gen_tcp.send(socket, head)
        Process.sleep(100)
        :gen_tcp.send(socket, "late")
        :gen_tcp.shutdown(socket, :write)
      end

      client = serve([respond, respond], receive_timeout: 20)

      assert Enum.to_list(Container.stream_logs!(client, "web", follow: true)) == [stdout: "late"]
      stream = Container.stream_logs!(client, "web")
      assert_raise TransportError, ~r/timeout/, fn -> Enum.to_list(stream) end
    end

    test "gives out what came before an error, then raises and closes" do
      client = serve({:hang, 200, @multiplexed, [frame(1, "a") <> frame(3, "driver failed")]})
      test = self()

      assert_raise APIError, "driver failed", fn ->
        client |> Container.stream_logs!("web") |> Enum.each(&send(test, &1))
      end

      assert_received {:stdout, "a"}
      assert assert_closed()
    end

    test "closes the connection when the reader raises" do
      client = serve({:hang, 200, @multiplexed, [frame(1, "a")]})
      stream = Container.stream_logs!(client, "web")

      assert_raise RuntimeError, fn ->
        Enum.each(stream, fn _frame -> raise "reader failed" end)
      end

      assert assert_closed()
    end
  end

  test "changes/2" do
    client = serve([{200, [%{"Kind" => 1, "Path" => "/a"}]}, {200, nil}, @not_found])

    assert Container.changes(client, "web") == {:ok, [%{"Kind" => 1, "Path" => "/a"}]}
    assert_request("GET", "/v1.57/containers/web/changes")
    assert Container.changes(client, "web") == {:ok, []}
    assert_raise APIError, fn -> Container.changes!(client, "web") end
  end

  test "export/2 and stream_export!/2" do
    client =
      serve([
        {:stream, 200, [], ["ta", "r"]},
        @not_found,
        {:stream, 200, [], ["ta", "r"]},
        @not_found
      ])

    assert Container.export(client, "web") == {:ok, "tar"}
    assert_request("GET", "/v1.57/containers/web/export")
    assert_raise APIError, fn -> Container.export!(client, "web") end

    assert client |> Container.stream_export!("web") |> Enum.join() == "tar"
    assert_raise APIError, fn -> client |> Container.stream_export!("web") |> Stream.run() end
  end

  test "stats/3" do
    client = serve([{200, %{"name" => "/web"}}, @not_found])

    assert Container.stats(client, "web", one_shot: true) == {:ok, %{"name" => "/web"}}

    assert_request("GET", "/v1.57/containers/web/stats",
      query: [{"stream", "false"}, {"one-shot", "true"}]
    )

    assert_raise APIError, fn -> Container.stats!(client, "web") end
  end

  test "stream_stats!/2" do
    client = serve([{:hang, 200, [], [~s({"n":1}\n), ~s({"n":2}\n)]}, @not_found])

    assert client |> Container.stream_stats!("web") |> Enum.take(1) == [%{"n" => 1}]
    assert_request("GET", "/v1.57/containers/web/stats", query: [{"stream", "true"}])
    assert assert_closed()
    assert_raise APIError, fn -> client |> Container.stream_stats!("web") |> Enum.take(1) end
  end

  test "resize/3" do
    client = serve([{200, ""}, @not_found])

    assert Container.resize(client, "web", height: 40, width: 120) == :ok
    assert_request("POST", "/v1.57/containers/web/resize", query: [{"h", "40"}, {"w", "120"}])
    assert_raise APIError, fn -> Container.resize!(client, "web", height: 1, width: 1) end

    assert_raise NimbleOptions.ValidationError, fn ->
      Container.resize(client, "web", height: 1)
    end
  end

  test "start/3" do
    client = serve([{204, ""}, {304, ""}, @not_found])

    assert Container.start(client, "web", detach_keys: "ctrl-x") == :ok
    assert_request("POST", "/v1.57/containers/web/start", query: [{"detachKeys", "ctrl-x"}])
    assert Container.start!(client, "web") == :ok
    assert Container.start(client, "web") == {:error, @not_found_error}
  end

  test "stop/3" do
    client = serve([{204, ""}, {304, ""}, @not_found])

    assert Container.stop(client, "web", signal: "SIGINT", timeout: 5) == :ok

    assert_request("POST", "/v1.57/containers/web/stop",
      query: [{"signal", "SIGINT"}, {"t", "5"}]
    )

    assert Container.stop!(client, "web") == :ok
    assert Container.stop(client, "web") == {:error, @not_found_error}
  end

  test "stop/3 gives the daemon the time it was told to wait" do
    respond = fn socket, _request ->
      Process.sleep(100)
      :gen_tcp.send(socket, "HTTP/1.1 204 No Content\r\n\r\n")
    end

    client = serve([respond, respond, respond], receive_timeout: 20)

    assert Container.stop(client, "web", timeout: 1) == :ok
    assert Container.stop(client, "web", timeout: -1) == :ok
    assert {:error, %TransportError{reason: :timeout}} = Container.stop(client, "web")
  end

  test "restart/3" do
    client = serve([{204, ""}, @not_found])

    assert Container.restart(client, "web", signal: "SIGINT", timeout: 5) == :ok

    assert_request("POST", "/v1.57/containers/web/restart",
      query: [{"signal", "SIGINT"}, {"t", "5"}]
    )

    assert_raise APIError, fn -> Container.restart!(client, "web") end
  end

  test "kill/3" do
    client = serve([{204, ""}, {409, %{"message" => "not running"}}])

    assert Container.kill(client, "web", signal: "SIGHUP") == :ok
    assert_request("POST", "/v1.57/containers/web/kill", query: [{"signal", "SIGHUP"}])

    assert Container.kill(client, "web") ==
             {:error, %APIError{message: "not running", reason: :conflict, status: 409}}
  end

  test "update/3" do
    client = serve([{200, %{"Warnings" => nil}}, @not_found])

    assert Container.update(client, "web", %{"Memory" => 1}) == {:ok, %{"Warnings" => nil}}
    assert_request("POST", "/v1.57/containers/web/update", body: %{"Memory" => 1})
    assert_raise APIError, fn -> Container.update!(client, "web", %{}) end
  end

  test "rename/3" do
    client = serve([{204, ""}, @not_found])

    assert Container.rename(client, "web", "new name") == :ok
    assert_request("POST", "/v1.57/containers/web/rename", query: [{"name", "new name"}])
    assert_raise APIError, fn -> Container.rename!(client, "web", "b") end
  end

  test "pause/2 and unpause/2" do
    client = serve([{204, ""}, @not_found, {204, ""}, @not_found])

    assert Container.pause(client, "web") == :ok
    assert_request("POST", "/v1.57/containers/web/pause")
    assert_raise APIError, fn -> Container.pause!(client, "web") end
    assert_request("POST", "/v1.57/containers/web/pause")

    assert Container.unpause(client, "web") == :ok
    assert_request("POST", "/v1.57/containers/web/unpause")
    assert_raise APIError, fn -> Container.unpause!(client, "web") end
  end

  describe "attach/3" do
    test "opens a session" do
      respond = fn socket, _request ->
        :gen_tcp.send(socket, [upgrade_head("multiplexed"), frame(1, "early")])
        {:ok, "input"} = :gen_tcp.recv(socket, 5)
        :gen_tcp.send(socket, frame(2, "late"))
        :gen_tcp.shutdown(socket, :write)
      end

      client = serve(respond, receive_timeout: 500)

      assert {:ok, session} = Container.attach(client, "web", stdin: true, logs: true)
      assert {:ok, {[stdout: "early"], session}} = Session.recv(session)
      assert {:error, %TransportError{reason: :timeout}} = Session.recv(session, 10)
      assert Session.write(session, "input") == :ok
      assert Enum.to_list(Session.stream!(session)) == [stderr: "late"]

      assert_request("POST", "/v1.57/containers/web/attach",
        query: [
          {"stream", "true"},
          {"logs", "true"},
          {"stderr", "true"},
          {"stdin", "true"},
          {"stdout", "true"}
        ],
        headers: [{"connection", "Upgrade"}, {"upgrade", "tcp"}]
      )

      assert assert_closed()
    end

    test "reports errors, which are plain text here, and connections that are not upgraded" do
      client =
        serve([
          {404, @raw, "No such container: web\r\n"},
          {200, @raw, ""},
          {404, @raw, "No such container: web\r\n"}
        ])

      assert Container.attach(client, "web") == {:error, @not_found_error}
      assert {:error, %TransportError{reason: :not_upgraded}} = Container.attach(client, "web")
      assert_raise APIError, fn -> Container.attach!(client, "web") end
    end
  end

  test "wait/3" do
    client = serve([{200, %{"StatusCode" => 3}}, @not_found])

    assert Container.wait(client, "web", condition: :next_exit) == {:ok, %{"StatusCode" => 3}}
    assert_request("POST", "/v1.57/containers/web/wait", query: [{"condition", "next-exit"}])
    assert_raise APIError, fn -> Container.wait!(client, "web") end
  end

  test "delete/3" do
    client = serve([{204, ""}, @not_found])

    assert Container.delete(client, "web", force: true, link: false, volumes: true) == :ok

    assert_request("DELETE", "/v1.57/containers/web",
      query: [{"force", "true"}, {"link", "false"}, {"v", "true"}]
    )

    assert_raise APIError, fn -> Container.delete!(client, "web") end
  end

  test "archive_info/3" do
    stat = %{"name" => "hosts", "size" => 12}
    header = {"X-Docker-Container-Path-Stat", stat |> JSON.encode!() |> Base.encode64()}
    client = serve([{200, [header], ""}, {404, ""}])

    assert Container.archive_info(client, "web", "/etc/hosts") == {:ok, stat}
    assert_request("HEAD", "/v1.57/containers/web/archive", query: [{"path", "/etc/hosts"}])

    assert_raise APIError, "the daemon answered with status 404 (not_found)", fn ->
      Container.archive_info!(client, "web", "/nope")
    end
  end

  test "archive/3 and stream_archive!/3" do
    client =
      serve([
        {:stream, 200, [], ["ta", "r"]},
        @not_found,
        {:stream, 200, [], ["ta", "r"]},
        @not_found
      ])

    assert Container.archive(client, "web", "/etc/a b") == {:ok, "tar"}
    assert_request("GET", "/v1.57/containers/web/archive", query: [{"path", "/etc/a b"}])
    assert_raise APIError, fn -> Container.archive!(client, "web", "/nope") end

    assert client |> Container.stream_archive!("web", "/etc") |> Enum.join() == "tar"

    assert_raise APIError, fn ->
      client |> Container.stream_archive!("web", "/") |> Stream.run()
    end
  end

  test "put_archive/5" do
    client = serve([{200, ""}, {:reject, 404, %{"message" => "No such container: web"}}])
    opts = [copy_uid_gid: true, no_overwrite_dir_non_dir: true]

    assert Container.put_archive(client, "web", "/srv", ["ta", "r"], opts) == :ok

    assert_request("PUT", "/v1.57/containers/web/archive",
      query: [{"path", "/srv"}, {"copyUIDGID", "true"}, {"noOverwriteDirNonDir", "true"}],
      body: "tar",
      headers: [{"content-type", "application/x-tar"}]
    )

    assert_raise APIError, fn -> Container.put_archive!(client, "web", "/srv", ["tar"]) end
  end

  test "prune/2" do
    result = %{"ContainersDeleted" => nil, "SpaceReclaimed" => 0}
    client = serve([{200, result}, {500, %{"message" => "broken"}}])

    assert Container.prune(client, filters: %{"until" => "24h", "label!" => ["keep"]}) ==
             {:ok, result}

    assert_request("POST", "/v1.57/containers/prune",
      query: [{"filters", ~s({"label!":["keep"],"until":["24h"]})}]
    )

    assert_raise APIError, fn -> Container.prune!(client) end
  end

  test "encodes IDs, and refuses the ones that would reach another operation" do
    client = serve([{200, %{}}])

    assert Container.inspect(client, "a/b?c d") == {:ok, %{}}
    assert_request("GET", "/v1.57/containers/a%2Fb%3Fc%20d/json")

    for id <- ["", ".", ".."] do
      assert_raise ArgumentError, ~r/expected an ID or a name/, fn ->
        Container.delete(client, id)
      end
    end
  end

  defp upgrade_head(kind) do
    "HTTP/1.1 101 UPGRADED\r\nContent-Type: application/vnd.docker.#{kind}-stream\r\n" <>
      "Connection: Upgrade\r\nUpgrade: tcp\r\n\r\n"
  end
end
