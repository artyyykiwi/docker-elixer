defmodule DockerElixir.VolumeTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Volume

  @not_found {404, %{"message" => "no such volume"}}

  test "list/2" do
    result = %{"Volumes" => [%{"Name" => "a"}], "Warnings" => nil}
    client = serve([{200, result}, @not_found])

    assert Volume.list(client, filters: [dangling: true]) == {:ok, result}
    assert_request("GET", "/v1.57/volumes", query: [{"filters", ~s({"dangling":["true"]})}])
    assert_raise APIError, fn -> Volume.list!(client) end
  end

  test "create/2" do
    client = serve([{201, %{"Name" => "a"}}, {201, %{"Name" => "b"}}, @not_found])

    assert Volume.create(client, %{"Name" => "a"}) == {:ok, %{"Name" => "a"}}
    assert_request("POST", "/v1.57/volumes/create", body: %{"Name" => "a"})
    assert Volume.create(client) == {:ok, %{"Name" => "b"}}
    assert_request("POST", "/v1.57/volumes/create", body: %{})
    assert_raise APIError, fn -> Volume.create!(client) end
  end

  test "inspect/2" do
    client = serve([{200, %{"Name" => "a"}}, @not_found, @not_found])

    assert Volume.inspect(client, "a") == {:ok, %{"Name" => "a"}}
    assert_request("GET", "/v1.57/volumes/a")

    assert Volume.inspect(client, "a") ==
             {:error, %APIError{message: "no such volume", reason: :not_found, status: 404}}

    assert_raise APIError, fn -> Volume.inspect!(client, "a") end
  end

  test "update/4" do
    client = serve([{200, ""}, @not_found])

    assert Volume.update(client, "a", 7, %{"Availability" => "drain"}) == :ok

    assert_request("PUT", "/v1.57/volumes/a",
      query: [{"version", "7"}],
      body: %{"Spec" => %{"Availability" => "drain"}}
    )

    assert_raise APIError, fn -> Volume.update!(client, "a", 7, %{}) end
  end

  test "delete/3" do
    client = serve([{204, ""}, @not_found])

    assert Volume.delete(client, "a", force: true) == :ok
    assert_request("DELETE", "/v1.57/volumes/a", query: [{"force", "true"}])
    assert_raise APIError, fn -> Volume.delete!(client, "a") end
  end

  test "prune/2" do
    result = %{"VolumesDeleted" => nil, "SpaceReclaimed" => 0}
    client = serve([{200, result}, @not_found])

    assert Volume.prune(client, filters: [all: true]) == {:ok, result}
    assert_request("POST", "/v1.57/volumes/prune", query: [{"filters", ~s({"all":["true"]})}])
    assert_raise APIError, fn -> Volume.prune!(client) end
  end
end
