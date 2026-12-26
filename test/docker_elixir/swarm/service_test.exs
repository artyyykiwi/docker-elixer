defmodule DockerElixir.ServiceTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Service

  @auth %{"identitytoken" => "t"}
  @multiplexed [{"Content-Type", "application/vnd.docker.multiplexed-stream"}]
  @not_found {404, %{"message" => "service web not found"}}

  test "list/2" do
    client = serve([{200, [%{"ID" => "a"}]}, @not_found])

    assert Service.list(client, status: true, filters: [name: "web"]) == {:ok, [%{"ID" => "a"}]}

    assert_request("GET", "/v1.57/services",
      query: [{"filters", ~s({"name":["web"]})}, {"status", "true"}]
    )

    assert_raise APIError, fn -> Service.list!(client) end
  end

  test "create/3" do
    client = serve([{201, %{"ID" => "a"}}, @not_found])

    assert Service.create(client, %{"Name" => "web"}, auth: @auth) == {:ok, %{"ID" => "a"}}

    assert_request("POST", "/v1.57/services/create",
      body: %{"Name" => "web"},
      headers: [{"x-registry-auth", Base.url_encode64(~s({"identitytoken":"t"}))}]
    )

    assert_raise APIError, fn -> Service.create!(client, %{}) end
  end

  test "inspect/3" do
    client = serve([{200, %{"ID" => "a"}}, @not_found])

    assert Service.inspect(client, "web", insert_defaults: true) == {:ok, %{"ID" => "a"}}
    assert_request("GET", "/v1.57/services/web", query: [{"insertDefaults", "true"}])
    assert_raise APIError, fn -> Service.inspect!(client, "web") end
  end

  test "delete/2" do
    client = serve([{200, ""}, @not_found])

    assert Service.delete(client, "web") == :ok
    assert_request("DELETE", "/v1.57/services/web")
    assert_raise APIError, fn -> Service.delete!(client, "web") end
  end

  test "update/5" do
    client = serve([{200, %{"Warnings" => nil}}, {200, %{}}, @not_found])

    opts = [auth: @auth, registry_auth_from: :previous_spec, rollback: :previous]

    assert Service.update(client, "web", 7, %{"Name" => "web"}, opts) ==
             {:ok, %{"Warnings" => nil}}

    assert_request("POST", "/v1.57/services/web/update",
      query: [{"registryAuthFrom", "previous-spec"}, {"rollback", "previous"}, {"version", "7"}],
      body: %{"Name" => "web"},
      headers: [{"x-registry-auth", Base.url_encode64(~s({"identitytoken":"t"}))}]
    )

    assert Service.update!(client, "web", 7, %{}, registry_auth_from: :spec) == %{}

    assert_request("POST", "/v1.57/services/web/update",
      query: [{"registryAuthFrom", "spec"}, {"version", "7"}],
      body: %{}
    )

    assert_raise APIError, fn -> Service.update!(client, "web", 7, %{}) end
  end

  test "logs/3" do
    client = serve([{200, @multiplexed, frame(1, "a")}, @not_found])

    assert Service.logs(client, "web", details: true, tail: 1) == {:ok, [stdout: "a"]}

    assert_request("GET", "/v1.57/services/web/logs",
      query: [{"details", "true"}, {"stderr", "true"}, {"stdout", "true"}, {"tail", "1"}]
    )

    assert_raise APIError, fn -> Service.logs!(client, "web") end
  end

  test "stream_logs!/3" do
    client = serve([{:hang, 200, @multiplexed, [frame(1, "a"), frame(1, "b")]}, @not_found])

    assert client |> Service.stream_logs!("web", follow: true) |> Enum.take(1) == [stdout: "a"]

    assert_request("GET", "/v1.57/services/web/logs",
      query: [{"follow", "true"}, {"stderr", "true"}, {"stdout", "true"}]
    )

    assert assert_closed()
    assert_raise APIError, fn -> client |> Service.stream_logs!("web") |> Stream.run() end
  end
end
