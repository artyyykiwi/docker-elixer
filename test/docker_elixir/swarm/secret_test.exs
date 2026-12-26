defmodule DockerElixir.SecretTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Secret

  @not_found {404, %{"message" => "secret abc not found"}}

  test "list/2" do
    client = serve([{200, [%{"ID" => "a"}]}, @not_found])

    assert Secret.list(client, filters: [name: "a"]) == {:ok, [%{"ID" => "a"}]}
    assert_request("GET", "/v1.57/secrets", query: [{"filters", ~s({"name":["a"]})}])
    assert_raise APIError, fn -> Secret.list!(client) end
  end

  test "create/2" do
    spec = %{"Name" => "a", "Data" => Base.encode64("data")}
    client = serve([{201, %{"ID" => "abc"}}, {409, %{"message" => "already exists"}}])

    assert Secret.create(client, spec) == {:ok, %{"ID" => "abc"}}
    assert_request("POST", "/v1.57/secrets/create", body: spec)
    assert_raise APIError, "already exists", fn -> Secret.create!(client, spec) end
  end

  test "inspect/2" do
    client = serve([{200, %{"ID" => "abc"}}, @not_found])

    assert Secret.inspect(client, "abc") == {:ok, %{"ID" => "abc"}}
    assert_request("GET", "/v1.57/secrets/abc")
    assert_raise APIError, fn -> Secret.inspect!(client, "abc") end
  end

  test "delete/2" do
    client = serve([{204, ""}, @not_found])

    assert Secret.delete(client, "abc") == :ok
    assert_request("DELETE", "/v1.57/secrets/abc")
    assert_raise APIError, fn -> Secret.delete!(client, "abc") end
  end

  test "update/4" do
    client = serve([{200, ""}, @not_found])

    assert Secret.update(client, "abc", 7, %{"Name" => "a"}) == :ok

    assert_request("POST", "/v1.57/secrets/abc/update",
      query: [{"version", "7"}],
      body: %{"Name" => "a"}
    )

    assert_raise APIError, fn -> Secret.update!(client, "abc", 7, %{}) end
  end
end
