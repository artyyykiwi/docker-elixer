defmodule DockerElixir.PluginTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Plugin

  @auth %{"identitytoken" => "t"}
  @auth_header {"x-registry-auth", Base.url_encode64(~s({"identitytoken":"t"}))}
  @not_found {404, %{"message" => "plugin not found"}}
  @privileges [%{"Name" => "network", "Description" => "", "Value" => ["host"]}]

  test "list/2" do
    client = serve([{200, [%{"Id" => "a"}]}, @not_found])

    assert Plugin.list(client, filters: [enable: true]) == {:ok, [%{"Id" => "a"}]}
    assert_request("GET", "/v1.57/plugins", query: [{"filters", ~s({"enable":["true"]})}])
    assert_raise APIError, fn -> Plugin.list!(client) end
  end

  test "get_privileges/3" do
    client = serve([{200, @privileges}, {200, nil}, @not_found])

    assert Plugin.get_privileges(client, "a/b:1", auth: @auth) == {:ok, @privileges}

    assert_request("GET", "/v1.57/plugins/privileges",
      query: [{"remote", "a/b:1"}],
      headers: [@auth_header]
    )

    assert Plugin.get_privileges!(client, "a/b") == []
    assert_raise APIError, fn -> Plugin.get_privileges!(client, "a/b") end
  end

  test "pull/4" do
    failure = ~s({"errorDetail":{"message":"incorrect privileges"}}\n)
    client = serve([{200, ~s({"status":"ok"}\n)}, {200, failure}, @not_found])

    assert Plugin.pull(client, "a/b", @privileges, auth: @auth, name: "b") == :ok

    assert_request("POST", "/v1.57/plugins/pull",
      query: [{"name", "b"}, {"remote", "a/b"}],
      body: @privileges,
      headers: [@auth_header]
    )

    assert Plugin.pull(client, "a/b", []) ==
             {:error, %APIError{message: "incorrect privileges", reason: :stream_failed}}

    assert_raise APIError, fn -> Plugin.pull!(client, "a/b", []) end
  end

  test "inspect/2" do
    client = serve([{200, %{"Id" => "a"}}, @not_found])

    assert Plugin.inspect(client, "a/b:1") == {:ok, %{"Id" => "a"}}
    assert_request("GET", "/v1.57/plugins/a/b:1/json")
    assert_raise APIError, fn -> Plugin.inspect!(client, "a/b") end
  end

  test "delete/3" do
    client = serve([{200, ""}, @not_found])

    assert Plugin.delete(client, "a/b", force: true) == :ok
    assert_request("DELETE", "/v1.57/plugins/a/b", query: [{"force", "true"}])
    assert_raise APIError, fn -> Plugin.delete!(client, "a/b") end
  end

  test "enable/3 and disable/3" do
    client = serve([{200, ""}, @not_found, {200, ""}, @not_found])

    assert Plugin.enable(client, "a/b", timeout: 30) == :ok
    assert_request("POST", "/v1.57/plugins/a/b/enable", query: [{"timeout", "30"}])
    assert_raise APIError, fn -> Plugin.enable!(client, "a/b") end
    assert_request("POST", "/v1.57/plugins/a/b/enable")

    assert Plugin.disable(client, "a/b", force: true) == :ok
    assert_request("POST", "/v1.57/plugins/a/b/disable", query: [{"force", "true"}])
    assert_raise APIError, fn -> Plugin.disable!(client, "a/b") end
  end

  test "upgrade/5" do
    client = serve([{204, ""}, @not_found])

    assert Plugin.upgrade(client, "a/b", "a/b:2", @privileges, auth: @auth) == :ok

    assert_request("POST", "/v1.57/plugins/a/b/upgrade",
      query: [{"remote", "a/b:2"}],
      body: @privileges,
      headers: [@auth_header]
    )

    assert_raise APIError, fn -> Plugin.upgrade!(client, "a/b", "a/b:2", []) end
  end

  test "create/3" do
    client = serve([{204, ""}, @not_found])

    assert Plugin.create(client, "a/b", "tar") == :ok
    assert_request("POST", "/v1.57/plugins/create", query: [{"name", "a/b"}], body: "tar")
    assert_raise APIError, fn -> Plugin.create!(client, "a/b", "tar") end
  end

  test "push/3" do
    client = serve([{200, ""}, @not_found])

    assert Plugin.push(client, "a/b", auth: @auth) == :ok
    assert_request("POST", "/v1.57/plugins/a/b/push", headers: [@auth_header])
    assert_raise APIError, fn -> Plugin.push!(client, "a/b") end
  end

  test "set/3" do
    client = serve([{204, ""}, @not_found])

    assert Plugin.set(client, "a/b", ["DEBUG=1"]) == :ok
    assert_request("POST", "/v1.57/plugins/a/b/set", body: ["DEBUG=1"])
    assert_raise APIError, fn -> Plugin.set!(client, "a/b", []) end
  end
end
