defmodule DockerElixir.ExecTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Exec
  alias DockerElixir.Session

  @not_found {404, %{"message" => "No such exec instance: abc"}}
  @not_found_error %APIError{
    message: "No such exec instance: abc",
    reason: :not_found,
    status: 404
  }

  test "create/3" do
    config = %{"AttachStdout" => true, "Cmd" => ["ls"]}
    client = serve([{201, %{"Id" => "abc"}}, {409, %{"message" => "container is not running"}}])

    assert Exec.create(client, "web", config) == {:ok, %{"Id" => "abc"}}
    assert_request("POST", "/v1.57/containers/web/exec", body: config)

    assert_raise APIError, "container is not running", fn ->
      Exec.create!(client, "web", config)
    end
  end

  describe "start/3" do
    test "connects to the command" do
      client = serve(&echo_once/2)

      assert {:ok, session} = Exec.start(client, "abc", tty: true, console_size: {40, 120})
      assert Session.write!(session, "ls\n") == :ok
      assert Session.close_write!(session) == :ok
      assert {[stdout: "ls\n"], session} = Session.recv!(session)
      assert Session.recv!(session) == {:eof, session}
      assert Session.close(session) == :ok

      assert_request("POST", "/v1.57/exec/abc/start",
        body: %{"ConsoleSize" => [40, 120], "Detach" => false, "Tty" => true},
        headers: [{"connection", "Upgrade"}, {"upgrade", "tcp"}]
      )
    end

    test "reports errors" do
      client = serve([@not_found, @not_found])
      assert Exec.start(client, "abc") == {:error, @not_found_error}
      assert_raise APIError, fn -> Exec.start!(client, "abc") end
    end
  end

  test "a session does not show what it holds" do
    client = serve(&echo_once/2)
    {:ok, session} = Exec.start(client, "abc")
    assert inspect(session) == "#DockerElixir.Session<...>"
    Session.close(session)
  end

  test "start_detached/2" do
    client = serve([{200, ""}, @not_found])

    assert Exec.start_detached(client, "abc") == :ok
    assert_request("POST", "/v1.57/exec/abc/start", body: %{"Detach" => true})
    assert_raise APIError, fn -> Exec.start_detached!(client, "abc") end
  end

  test "resize/3" do
    client = serve([{200, ""}, @not_found])

    assert Exec.resize(client, "abc", height: 40, width: 120) == :ok
    assert_request("POST", "/v1.57/exec/abc/resize", query: [{"h", "40"}, {"w", "120"}])
    assert_raise APIError, fn -> Exec.resize!(client, "abc", height: 1, width: 1) end
  end

  test "inspect/2" do
    client = serve([{200, %{"ExitCode" => 0}}, @not_found])

    assert Exec.inspect(client, "abc") == {:ok, %{"ExitCode" => 0}}
    assert_request("GET", "/v1.57/exec/abc/json")
    assert_raise APIError, fn -> Exec.inspect!(client, "abc") end
  end

  defp echo_once(socket, _request) do
    head = "HTTP/1.1 101 UPGRADED\r\nContent-Type: application/vnd.docker.raw-stream\r\n\r\n"
    :ok = :gen_tcp.send(socket, head)

    with {:ok, data} <- :gen_tcp.recv(socket, 0, 2_000) do
      :gen_tcp.send(socket, data)
      :gen_tcp.shutdown(socket, :write)
    end
  end
end
