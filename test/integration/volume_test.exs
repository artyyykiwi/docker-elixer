defmodule DockerElixir.Integration.VolumeTest do
  use ExUnit.Case, async: true

  import DockerElixir.RealDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Volume

  @moduletag :docker

  setup_all :setup_client

  test "keeps data between containers", %{client: client} do
    name = unique_name()
    on_exit(fn -> Volume.delete(client, name, force: true) end)

    assert {:ok, %{"Name" => ^name}} =
             Volume.create(client, %{"Labels" => labels(), "Name" => name})

    assert {:ok, %{"Driver" => "local"}} = Volume.inspect(client, name)
    assert {:ok, %{"Volumes" => volumes}} = Volume.list(client, filters: label_filter())
    assert name in Enum.map(volumes, & &1["Name"])

    config = %{
      "HostConfig" => %{"Binds" => ["#{name}:/data"]},
      "Image" => image(),
      "Labels" => labels()
    }

    write = Map.put(config, "Cmd", ["sh", "-c", "echo saved > /data/file"])
    read = Map.put(config, "Cmd", ["cat", "/data/file"])
    assert {:ok, _output} = DockerElixir.run(client, write)
    assert {:ok, %{stdout: "saved\n"}} = DockerElixir.run(client, read)

    assert Volume.delete(client, name) == :ok
    assert {:error, %APIError{reason: :not_found}} = Volume.inspect(client, name)
  end

  test "prunes only what it is told to", %{client: client} do
    name = unique_name()
    on_exit(fn -> Volume.delete(client, name, force: true) end)

    labels = Map.put(labels(), name, "true")
    assert {:ok, _volume} = Volume.create(client, %{"Labels" => labels, "Name" => name})

    filters = %{"all" => true, "label" => ["docker_elixir.test=true", "#{name}=true"]}
    assert {:ok, %{"VolumesDeleted" => [^name]}} = Volume.prune(client, filters: filters)
  end
end
