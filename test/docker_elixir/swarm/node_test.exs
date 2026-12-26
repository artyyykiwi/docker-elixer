defmodule DockerElixir.NodeTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Node

  @not_found {404, %{"message" => "node n1 not found"}}

  test "list/2" do
    client = serve([{200, [%{"ID" => "a"}]}, @not_found])

    assert Node.list(client, filters: [role: "manager"]) == {:ok, [%{"ID" => "a"}]}
    assert_request("GET", "/v1.57/nodes", query: [{"filters", ~s({"role":["manager"]})}])
    assert_raise APIError, fn -> Node.list!(client) end
  end

  test "inspect/2" do
    client = serve([{200, %{"ID" => "a"}}, @not_found])

    assert Node.inspect(client, "n1") == {:ok, %{"ID" => "a"}}
    assert_request("GET", "/v1.57/nodes/n1")
    assert_raise APIError, "node n1 not found", fn -> Node.inspect!(client, "n1") end
  end

  test "delete/3" do
    client = serve([{200, ""}, @not_found])

    assert Node.delete(client, "n1", force: true) == :ok
    assert_request("DELETE", "/v1.57/nodes/n1", query: [{"force", "true"}])
    assert_raise APIError, fn -> Node.delete!(client, "n1") end
  end

  test "update/4" do
    client = serve([{200, ""}, @not_found])

    assert Node.update(client, "n1", 7, %{"Role" => "manager"}) == :ok

    assert_request("POST", "/v1.57/nodes/n1/update",
      query: [{"version", "7"}],
      body: %{"Role" => "manager"}
    )

    assert_raise APIError, fn -> Node.update!(client, "n1", 7, %{}) end
  end
end
