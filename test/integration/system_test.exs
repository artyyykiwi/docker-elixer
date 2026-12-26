defmodule DockerElixir.Integration.SystemTest do
  use ExUnit.Case, async: true

  import DockerElixir.RealDaemon

  alias DockerElixir.Container
  alias DockerElixir.System

  @moduletag :docker

  setup_all :setup_client

  test "describes the daemon", %{client: client} do
    assert {:ok, _ping} = System.ping(client)
    assert {:ok, %{"ApiVersion" => _version}} = System.version(client)
    assert {:ok, %{"ID" => _id}} = System.info(client)
    assert {:ok, %{}} = System.data_usage(client)
  end

  test "streams events", %{client: client} do
    since = DateTime.utc_now()
    id = start_container(client, ["true"])
    assert {:ok, _result} = Container.wait(client, id)

    events = System.stream_events!(client, filters: [container: id], since: since)
    assert events |> Enum.take(3) |> Enum.map(& &1["Action"]) == ["create", "start", "die"]
  end
end
