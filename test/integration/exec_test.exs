defmodule DockerElixir.Integration.ExecTest do
  use ExUnit.Case, async: true

  import DockerElixir.RealDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Exec
  alias DockerElixir.Session

  @moduletag :docker

  setup_all :setup_client

  setup %{client: client} do
    [container: start_container(client, ["sleep", "300"])]
  end

  test "talks to a command until it ends", %{client: client, container: container} do
    config = %{"AttachStderr" => true, "AttachStdin" => true, "AttachStdout" => true}
    config = Map.put(config, "Cmd", ["sh", "-c", "wc -c; echo oops >&2; exit 3"])

    assert {:ok, %{"Id" => id}} = Exec.create(client, container, config)
    assert {:ok, session} = Exec.start(client, id)
    assert Session.write(session, :binary.copy("x", 1_000_000)) == :ok
    assert Session.close_write(session) == :ok

    frames = session |> Session.stream!() |> Enum.to_list()
    assert Enum.sort(frames) == [stderr: "oops\n", stdout: "1000000\n"]
    assert {:ok, %{"ExitCode" => 3, "Running" => false}} = Exec.inspect(client, id)
  end

  test "uses a terminal", %{client: client, container: container} do
    config = %{"AttachStdin" => true, "AttachStdout" => true, "Cmd" => ["sh"], "Tty" => true}

    assert {:ok, %{"Id" => id}} = Exec.create(client, container, config)
    assert {:ok, session} = Exec.start(client, id, tty: true, console_size: {40, 120})
    assert Exec.resize(client, id, height: 50, width: 100) == :ok
    assert Session.write(session, "stty size; exit\n") == :ok

    output = session |> Session.stream!() |> Enum.map_join(fn {:stdout, data} -> data end)
    assert output =~ "50 100\r\n"
  end

  test "runs a command in the background", %{client: client, container: container} do
    assert {:ok, %{"Id" => id}} = Exec.create(client, container, %{"Cmd" => ["sleep", "300"]})
    assert Exec.start_detached(client, id) == :ok
    assert {:ok, %{"Running" => true}} = Exec.inspect(client, id)
  end

  test "reports a command that cannot start in the output", %{
    client: client,
    container: container
  } do
    config = %{"AttachStderr" => true, "AttachStdout" => true, "Cmd" => ["missing"]}

    assert {:ok, %{"Id" => id}} = Exec.create(client, container, config)
    assert {:ok, session} = Exec.start(client, id)

    assert session |> Session.stream!() |> Enum.map_join(&elem(&1, 1)) =~
             "executable file not found"

    assert {:ok, %{"ExitCode" => 127}} = Exec.inspect(client, id)
    assert {:error, %APIError{reason: :not_found}} = Exec.start(client, "missing")
  end
end
