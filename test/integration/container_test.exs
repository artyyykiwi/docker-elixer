defmodule DockerElixir.Integration.ContainerTest do
  use ExUnit.Case, async: true

  import DockerElixir.RealDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Container
  alias DockerElixir.ContainerExitError
  alias DockerElixir.Session

  @moduletag :docker

  setup_all :setup_client

  test "run/3 returns the output and leaves nothing behind", %{client: client} do
    name = unique_name()
    config = %{"Image" => image(), "Labels" => labels()}
    ok = Map.put(config, "Cmd", ["sh", "-c", "echo out; echo err >&2"])
    failing = Map.put(config, "Cmd", ["sh", "-c", "echo out; exit 4"])

    assert DockerElixir.run(client, ok, name: name) == {:ok, %{stderr: "err\n", stdout: "out\n"}}

    assert DockerElixir.run(client, failing, name: name) ==
             {:error, %ContainerExitError{exit_code: 4, stderr: "", stdout: "out\n"}}

    assert {:error, %APIError{reason: :not_found}} = Container.inspect(client, name)
  end

  test "goes through a whole life", %{client: client} do
    id = create_container(client, ["sleep", "300"])
    name = unique_name()

    assert Container.rename(client, id, name) == :ok
    assert Container.start(client, name) == :ok
    assert Container.start(client, name) == :ok
    assert {:ok, %{"State" => %{"Running" => true}}} = Container.inspect(client, name)

    filters = Map.put(label_filter(), "name", name)

    assert {:ok, [%{"Id" => ^id, "State" => "running"}]} =
             Container.list(client, filters: filters)

    assert {:ok, %{"Processes" => [_process | _]}} = Container.top(client, name)

    assert Container.restart(client, name, timeout: 0) == :ok
    assert Container.stop(client, name, timeout: 0) == :ok
    assert Container.stop(client, name) == :ok
    assert {:ok, %{"StatusCode" => 137}} = Container.wait(client, name)
    assert Container.delete(client, name) == :ok
    assert {:error, %APIError{reason: :not_found}} = Container.inspect(client, id)
  end

  test "pauses, and reports conflicts", %{client: client} do
    id = start_container(client, ["sleep", "300"])

    assert Container.pause(client, id) == :ok
    assert {:ok, %{"State" => %{"Paused" => true}}} = Container.inspect(client, id)
    assert Container.unpause(client, id) == :ok
    assert {:error, %APIError{reason: :conflict, status: 409}} = Container.delete(client, id)
    assert Container.kill(client, id, signal: "SIGKILL") == :ok
  end

  test "streams logs until the container ends", %{client: client} do
    id = start_container(client, ["sh", "-c", "for i in 1 2 3; do echo $i; sleep 0.2; done"])

    output =
      for {:stdout, data} <- Container.stream_logs!(client, id, follow: true), into: "", do: data

    assert output == "1\n2\n3\n"
    assert Container.logs(client, id, tail: 1) == {:ok, [stdout: "3\n"]}
  end

  test "stops following logs that never end", %{client: client} do
    id = start_container(client, ["sh", "-c", "while true; do echo y; sleep 0.1; done"])
    logs = Container.stream_logs!(client, id, follow: true)
    assert Enum.take(logs, 2) == [stdout: "y\n", stdout: "y\n"]
  end

  test "reads the raw output of a terminal", %{client: client} do
    id = start_container(client, ["sh", "-c", "echo out; echo err >&2"], %{"Tty" => true})
    assert {:ok, %{"StatusCode" => 0}} = Container.wait(client, id)

    assert {:ok, frames} = Container.logs(client, id)
    assert Enum.map_join(frames, fn {:stdout, data} -> data end) == "out\r\nerr\r\n"
  end

  test "attaches to a container", %{client: client} do
    config = %{"OpenStdin" => true, "StdinOnce" => true}
    id = create_container(client, ["cat"], config)

    assert {:ok, session} = Container.attach(client, id, stdin: true)
    assert Container.start(client, id) == :ok
    assert Session.write(session, "hello") == :ok
    assert {:ok, {[stdout: "hello"], session}} = Session.recv(session, 10_000)
    assert Session.close_write(session) == :ok
    assert session |> Session.stream!() |> Enum.to_list() == []
    assert {:ok, %{"StatusCode" => 0}} = Container.wait(client, id)
  end

  @tag :tmp_dir
  test "copies files in and out", %{client: client, tmp_dir: tmp_dir} do
    id = create_container(client, ["cat", "/tmp/a.txt"])

    assert Container.put_archive(client, id, "/tmp", tar(%{"a.txt" => "content"}, tmp_dir)) == :ok

    assert {:ok, %{"name" => "a.txt", "size" => 7}} =
             Container.archive_info(client, id, "/tmp/a.txt")

    assert {:ok, tar} = Container.archive(client, id, "/tmp/a.txt")
    assert untar(tar) == %{"a.txt" => "content"}
    assert {:ok, changes} = Container.changes(client, id)
    assert %{"Kind" => 1, "Path" => "/tmp/a.txt"} in changes

    assert client |> Container.stream_export!(id) |> Enum.reduce(0, &(byte_size(&1) + &2)) >
             100_000

    missing = Container.put_archive(client, "missing", "/tmp", :binary.copy("x", 5_000_000))
    assert {:error, %APIError{reason: :not_found}} = missing
  end

  test "reports resource usage", %{client: client} do
    id = start_container(client, ["sleep", "300"])

    assert {:ok, %{"id" => ^id}} = Container.stats(client, id)

    assert [%{"id" => ^id}, %{"id" => ^id}] =
             client |> Container.stream_stats!(id) |> Enum.take(2)
  end

  test "prunes only what it is told to", %{client: client} do
    label = unique_name()
    labels = Map.put(labels(), label, "true")
    id = start_container(client, ["true"], %{"Labels" => labels})
    assert {:ok, _result} = Container.wait(client, id)

    filters = %{"label" => ["docker_elixir.test=true", "#{label}=true"]}
    assert {:ok, %{"ContainersDeleted" => [^id]}} = Container.prune(client, filters: filters)
  end
end
