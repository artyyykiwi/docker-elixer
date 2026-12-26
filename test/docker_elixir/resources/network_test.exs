defmodule DockerElixir.NetworkTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Network

  @not_found {404, %{"message" => "network backend not found"}}

  test "list/2" do
    client = serve([{200, [%{"Id" => "a"}]}, @not_found])

    assert Network.list(client, filters: [driver: "bridge"]) == {:ok, [%{"Id" => "a"}]}
    assert_request("GET", "/v1.57/networks", query: [{"filters", ~s({"driver":["bridge"]})}])
    assert_raise APIError, fn -> Network.list!(client) end
  end

  test "inspect/3" do
    client = serve([{200, %{"Id" => "a"}}, @not_found, @not_found])

    assert Network.inspect(client, "backend", scope: :local, verbose: true) ==
             {:ok, %{"Id" => "a"}}

    assert_request("GET", "/v1.57/networks/backend",
      query: [{"scope", "local"}, {"verbose", "true"}]
    )

    assert Network.inspect(client, "backend") ==
             {:error,
              %APIError{message: "network backend not found", reason: :not_found, status: 404}}

    assert_raise APIError, fn -> Network.inspect!(client, "backend") end
  end

  test "delete/2" do
    active = {403, %{"message" => "has active endpoints"}}
    client = serve([{204, ""}, active, active])

    assert Network.delete(client, "backend") == :ok
    assert_request("DELETE", "/v1.57/networks/backend")

    assert Network.delete(client, "backend") ==
             {:error, %APIError{message: "has active endpoints", reason: :forbidden, status: 403}}

    assert_raise APIError, fn -> Network.delete!(client, "backend") end
  end

  test "create/2" do
    client = serve([{201, %{"Id" => "a", "Warning" => ""}}, @not_found])

    assert Network.create(client, %{"Name" => "backend"}) ==
             {:ok, %{"Id" => "a", "Warning" => ""}}

    assert_request("POST", "/v1.57/networks/create", body: %{"Name" => "backend"})
    assert_raise APIError, fn -> Network.create!(client, %{"Name" => "backend"}) end
  end

  test "connect/4" do
    client = serve([{200, ""}, @not_found])
    endpoint_config = %{"Aliases" => ["database"]}

    assert Network.connect(client, "backend", "db", endpoint_config: endpoint_config) == :ok

    assert_request("POST", "/v1.57/networks/backend/connect",
      body: %{"Container" => "db", "EndpointConfig" => endpoint_config}
    )

    assert_raise APIError, fn -> Network.connect!(client, "backend", "db") end
  end

  test "disconnect/4" do
    client = serve([{200, ""}, @not_found])

    assert Network.disconnect(client, "backend", "db", force: true) == :ok

    assert_request("POST", "/v1.57/networks/backend/disconnect",
      body: %{"Container" => "db", "Force" => true}
    )

    assert_raise APIError, fn -> Network.disconnect!(client, "backend", "db") end
  end

  test "prune/2" do
    client = serve([{200, %{"NetworksDeleted" => nil}}, @not_found])

    assert Network.prune(client, filters: [label: "a=b"]) == {:ok, %{"NetworksDeleted" => nil}}
    assert_request("POST", "/v1.57/networks/prune", query: [{"filters", ~s({"label":["a=b"]})}])
    assert_raise APIError, fn -> Network.prune!(client) end
  end
end
