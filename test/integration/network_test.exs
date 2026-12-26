defmodule DockerElixir.Integration.NetworkTest do
  use ExUnit.Case, async: true

  import DockerElixir.RealDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Network

  @moduletag :docker

  setup_all :setup_client

  test "connects containers", %{client: client} do
    name = unique_name()
    on_exit(fn -> Network.delete(client, name) end)

    assert {:ok, %{"Id" => id}} = Network.create(client, %{"Labels" => labels(), "Name" => name})
    assert {:error, %APIError{reason: :conflict}} = Network.create(client, %{"Name" => name})
    assert {:ok, networks} = Network.list(client, filters: label_filter())
    assert id in Enum.map(networks, & &1["Id"])

    container =
      start_container(client, ["sleep", "300"], %{"HostConfig" => %{"NetworkMode" => name}})

    assert {:ok, %{"Containers" => %{^container => _endpoint}}} = Network.inspect(client, name)
    assert {:error, %APIError{}} = Network.delete(client, name)

    assert Network.disconnect(client, name, container) == :ok

    assert Network.connect(client, name, container, endpoint_config: %{"Aliases" => ["db"]}) ==
             :ok

    assert Network.disconnect(client, name, container, force: true) == :ok
    assert Network.delete(client, name) == :ok
    assert {:error, %APIError{reason: :not_found}} = Network.inspect(client, name)
  end

  test "prunes only what it is told to", %{client: client} do
    name = unique_name()
    on_exit(fn -> Network.delete(client, name) end)

    labels = Map.put(labels(), name, "true")
    assert {:ok, _network} = Network.create(client, %{"Labels" => labels, "Name" => name})

    filters = %{"label" => ["docker_elixir.test=true", "#{name}=true"]}
    assert Network.prune(client, filters: filters) == {:ok, %{"NetworksDeleted" => [name]}}
  end
end
