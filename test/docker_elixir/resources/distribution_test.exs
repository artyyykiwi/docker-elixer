defmodule DockerElixir.DistributionTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Distribution

  test "inspect/3" do
    client = serve([{200, %{"Platforms" => []}}, {401, %{"message" => "denied"}}])

    assert Distribution.inspect(client, "ghcr.io/a/b:1", auth: %{"identitytoken" => "t"}) ==
             {:ok, %{"Platforms" => []}}

    assert_request("GET", "/v1.57/distribution/ghcr.io/a/b:1/json",
      headers: [{"x-registry-auth", Base.url_encode64(~s({"identitytoken":"t"}))}]
    )

    assert_raise APIError, "denied", fn -> Distribution.inspect!(client, "a") end
  end
end
