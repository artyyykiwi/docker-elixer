defmodule DockerElixir.SwarmTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Swarm

  @unavailable {503, %{"message" => "This node is not a swarm manager."}}
  @unavailable_error %APIError{
    message: "This node is not a swarm manager.",
    reason: :unavailable,
    status: 503
  }

  test "inspect/1" do
    client = serve([{200, %{"ID" => "a"}}, @unavailable, @unavailable])

    assert Swarm.inspect(client) == {:ok, %{"ID" => "a"}}
    assert_request("GET", "/v1.57/swarm")
    assert Swarm.inspect(client) == {:error, @unavailable_error}
    assert_raise APIError, fn -> Swarm.inspect!(client) end
  end

  test "init/2" do
    client = serve([{200, [], ~s("node-id"\n)}, @unavailable])

    assert Swarm.init(client, %{"ListenAddr" => "0.0.0.0"}) == {:ok, "node-id"}
    assert_request("POST", "/v1.57/swarm/init", body: %{"ListenAddr" => "0.0.0.0"})
    assert_raise APIError, fn -> Swarm.init!(client, %{}) end
  end

  test "join/2" do
    client = serve([{200, ""}, @unavailable])

    assert Swarm.join(client, %{"JoinToken" => "t"}) == :ok
    assert_request("POST", "/v1.57/swarm/join", body: %{"JoinToken" => "t"})
    assert_raise APIError, fn -> Swarm.join!(client, %{}) end
  end

  test "leave/2" do
    client = serve([{200, ""}, @unavailable])

    assert Swarm.leave(client, force: true) == :ok
    assert_request("POST", "/v1.57/swarm/leave", query: [{"force", "true"}])
    assert_raise APIError, fn -> Swarm.leave!(client) end
  end

  test "update/4" do
    client = serve([{200, ""}, @unavailable])

    opts = [
      rotate_manager_token: true,
      rotate_manager_unlock_key: true,
      rotate_worker_token: false
    ]

    assert Swarm.update(client, 7, %{"Name" => "default"}, opts) == :ok

    assert_request("POST", "/v1.57/swarm/update",
      query: [
        {"rotateManagerToken", "true"},
        {"rotateManagerUnlockKey", "true"},
        {"rotateWorkerToken", "false"},
        {"version", "7"}
      ],
      body: %{"Name" => "default"}
    )

    assert_raise APIError, fn -> Swarm.update!(client, 7, %{}) end
  end

  test "unlock_key/1 and unlock/2" do
    client = serve([{200, %{"UnlockKey" => "k"}}, @unavailable, {200, ""}, @unavailable])

    assert Swarm.unlock_key(client) == {:ok, %{"UnlockKey" => "k"}}
    assert_request("GET", "/v1.57/swarm/unlockkey")
    assert_raise APIError, fn -> Swarm.unlock_key!(client) end
    assert_request("GET", "/v1.57/swarm/unlockkey")

    assert Swarm.unlock(client, "k") == :ok
    assert_request("POST", "/v1.57/swarm/unlock", body: %{"UnlockKey" => "k"})
    assert_raise APIError, fn -> Swarm.unlock!(client, "k") end
  end
end
