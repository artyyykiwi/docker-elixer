defmodule DockerElixir.ImageTest do
  use ExUnit.Case, async: true

  import DockerElixir.FakeDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Image
  alias DockerElixir.VersionError

  @arm %{"os" => "linux", "architecture" => "arm64"}
  @arm_json ~s({"architecture":"arm64","os":"linux"})
  @auth %{"username" => "jane", "password" => "sesame?>"}
  @not_found {404, %{"message" => "No such image: app"}}
  @not_found_error %APIError{message: "No such image: app", reason: :not_found, status: 404}

  test "list/2" do
    client = serve([{200, [%{"Id" => "a"}]}, @not_found])

    opts = [
      all: true,
      digests: true,
      filters: %{reference: "a:*"},
      identity: true,
      manifests: true,
      shared_size: true
    ]

    assert Image.list(client, opts) == {:ok, [%{"Id" => "a"}]}

    assert_request("GET", "/v1.57/images/json",
      query: [
        {"all", "true"},
        {"digests", "true"},
        {"filters", ~s({"reference":["a:*"]})},
        {"identity", "true"},
        {"manifests", "true"},
        {"shared-size", "true"}
      ]
    )

    assert_raise APIError, fn -> Image.list!(client) end
  end

  describe "pull/3" do
    test "pulls the latest tag unless told otherwise" do
      images = [
        {"alpine", [{"fromImage", "alpine"}, {"tag", "latest"}]},
        {"alpine:3.22", [{"fromImage", "alpine:3.22"}]},
        {"localhost:5000/app", [{"fromImage", "localhost:5000/app"}, {"tag", "latest"}]},
        {"localhost:5000/a/b:1", [{"fromImage", "localhost:5000/a/b:1"}]},
        {"app@sha256:abc", [{"fromImage", "app@sha256:abc"}]}
      ]

      for {image, query} <- images do
        client = serve({200, ~s({"status":"Pulling"}\r\n{"status":"Done"}\r\n)})
        assert Image.pull(client, image) == :ok
        request = assert_request("POST", "/v1.57/images/create", query: query)
        refute Map.has_key?(request.headers, "x-registry-auth")
      end
    end

    test "sends credentials and the platform" do
      client = serve({200, ""})

      assert Image.pull!(client, "ghcr.io/jane/app:1", auth: @auth, platform: "linux/arm64") ==
               :ok

      request =
        assert_request("POST", "/v1.57/images/create",
          query: [{"fromImage", "ghcr.io/jane/app:1"}, {"platform", "linux/arm64"}]
        )

      header = request.headers["x-registry-auth"]
      assert header |> Base.url_decode64!() |> JSON.decode!() == @auth
      assert header =~ "_" or header =~ "-"
    end

    test "pulls every tag only on request" do
      client = serve({200, ""})
      assert Image.pull(client, "alpine", all_tags: true) == :ok
      assert_request("POST", "/v1.57/images/create", query: [{"fromImage", "alpine"}])
      assert_raise ArgumentError, fn -> Image.pull(client, "alpine:3", all_tags: true) end
    end

    test "fails before and after the success status" do
      failure =
        ~s({"status":"Pulling"}\n{"errorDetail":{"message":"no space left"},"error":"no space left"}\n)

      client = serve([@not_found, {200, failure}, {200, failure}])

      assert Image.pull(client, "app") == {:error, @not_found_error}

      assert Image.pull(client, "app") ==
               {:error, %APIError{message: "no space left", reason: :stream_failed}}

      assert_raise APIError, "no space left", fn -> Image.pull!(client, "app") end
    end

    test "does not show credentials in errors" do
      error =
        assert_raise NimbleOptions.ValidationError, fn ->
          Image.pull(serve([]), "app", auth: [password: "sesame"])
        end

      refute Exception.message(error) =~ "sesame"
      refute inspect(error) =~ "sesame"
    end
  end

  test "stream_pull!/3 streams the progress and can be cancelled" do
    client = serve([{:hang, 200, [], [~s({"id":"1"}\r\n{"id), ~s(":"2"}\r\n)]}, @not_found])

    assert client |> Image.stream_pull!("app:1") |> Enum.take(2) == [
             %{"id" => "1"},
             %{"id" => "2"}
           ]

    assert_request("POST", "/v1.57/images/create", query: [{"fromImage", "app:1"}])
    assert assert_closed()
    assert_raise APIError, fn -> client |> Image.stream_pull!("app:1") |> Stream.run() end
  end

  test "import_image/3" do
    done = ~s({"status":"Importing"}\n{"status":"sha256:abc"}\n)
    client = serve([{200, done}, {200, done}, {200, ~s({"status":"odd"}\n)}, @not_found])

    opts = [
      changes: ["ENV A=1", "CMD b"],
      message: "m",
      platform: "linux",
      repo: "base",
      tag: "1"
    ]

    assert Image.import_image(client, "tar", opts) == {:ok, "sha256:abc"}

    assert_request("POST", "/v1.57/images/create",
      query: [
        {"fromSrc", "-"},
        {"changes", "ENV A=1"},
        {"changes", "CMD b"},
        {"message", "m"},
        {"platform", "linux"},
        {"repo", "base"},
        {"tag", "1"}
      ],
      body: "tar",
      headers: [{"content-type", "application/octet-stream"}]
    )

    assert Image.import_image!(client, {:url, "https://example.com/a.tar"}) == "sha256:abc"

    assert_request("POST", "/v1.57/images/create",
      query: [{"fromSrc", "https://example.com/a.tar"}]
    )

    assert {:error, %APIError{reason: :stream_failed}} = Image.import_image(client, "tar")
    assert Image.import_image(client, "tar") == {:error, @not_found_error}
  end

  test "inspect/3 keeps slashes and colons in names" do
    client = serve([{200, %{"Id" => "a"}}, {200, %{}}, @not_found])
    name = "localhost:5000/jane/app:1.0"

    assert Image.inspect(client, name, platform: @arm) == {:ok, %{"Id" => "a"}}
    assert_request("GET", "/v1.57/images/#{name}/json", query: [{"platform", @arm_json}])
    assert Image.inspect(client, "a@sha256:b", manifests: true) == {:ok, %{}}
    assert_request("GET", "/v1.57/images/a%40sha256:b/json", query: [{"manifests", "true"}])
    assert_raise APIError, fn -> Image.inspect!(client, "app") end

    for name <- ["", "a//b", "../containers", "a/."] do
      assert_raise ArgumentError, fn -> Image.inspect(client, name) end
    end
  end

  test "attestations/3" do
    client = serve([{200, [%{"PredicateType" => "x"}]}, @not_found])
    opts = [platform: @arm, statement: true, types: ["a", "b"]]

    assert Image.attestations(client, "app", opts) == {:ok, [%{"PredicateType" => "x"}]}

    assert_request("GET", "/v1.57/images/app/attestations",
      query: [{"platform", @arm_json}, {"statement", "true"}, {"type", "a"}, {"type", "b"}]
    )

    assert_raise APIError, fn -> Image.attestations!(client, "app") end
  end

  test "history/3" do
    client = serve([{200, [%{"Id" => "a"}]}, @not_found])

    assert Image.history(client, "app", platform: @arm) == {:ok, [%{"Id" => "a"}]}
    assert_request("GET", "/v1.57/images/app/history", query: [{"platform", @arm_json}])
    assert_raise APIError, fn -> Image.history!(client, "app") end
  end

  describe "push/3" do
    test "pushes one tag, and always sends the credentials header" do
      client = serve([{200, ""}, {200, ""}, {200, ""}])

      assert Image.push(client, "localhost:5000/app:1.0", auth: @auth, platform: @arm) == :ok

      request =
        assert_request("POST", "/v1.57/images/localhost:5000/app/push",
          query: [{"platform", @arm_json}, {"tag", "1.0"}]
        )

      assert request.headers["x-registry-auth"] |> Base.url_decode64!() |> JSON.decode!() == @auth

      assert Image.push!(client, "app") == :ok

      assert_request("POST", "/v1.57/images/app/push",
        query: [{"tag", "latest"}],
        headers: [{"x-registry-auth", Base.url_encode64("{}")}]
      )

      assert Image.push(client, "app", all_tags: true) == :ok
      assert_request("POST", "/v1.57/images/app/push")
      assert_raise ArgumentError, fn -> Image.push(client, "app:1", all_tags: true) end
    end

    test "fails after the success status" do
      client = serve([{200, ~s({"errorDetail":{"message":"denied"}}\n)}, @not_found])

      assert Image.push(client, "app") ==
               {:error, %APIError{message: "denied", reason: :stream_failed}}

      assert_raise APIError, fn -> Image.push!(client, "app") end
    end
  end

  test "stream_push!/3" do
    client = serve([{200, ~s({"status":"a"}\n{"aux":{"Tag":"1"}}\n)}, @not_found])

    assert client |> Image.stream_push!("app:1") |> Enum.to_list() ==
             [%{"status" => "a"}, %{"aux" => %{"Tag" => "1"}}]

    assert_request("POST", "/v1.57/images/app/push", query: [{"tag", "1"}])
    assert_raise APIError, fn -> client |> Image.stream_push!("app:1") |> Stream.run() end
  end

  test "tag/3" do
    client = serve([{201, ""}, {201, ""}, @not_found])

    assert Image.tag(client, "app:1", "localhost:5000/app:2") == :ok

    assert_request("POST", "/v1.57/images/app:1/tag",
      query: [{"repo", "localhost:5000/app"}, {"tag", "2"}]
    )

    assert Image.tag!(client, "app", "localhost:5000/app") == :ok
    assert_request("POST", "/v1.57/images/app/tag", query: [{"repo", "localhost:5000/app"}])
    assert_raise APIError, fn -> Image.tag!(client, "app", "b") end
  end

  test "delete/3" do
    client = serve([{200, [%{"Untagged" => "app:1"}]}, @not_found])

    assert Image.delete(client, "app:1", force: true, no_prune: true, platforms: [@arm, @arm]) ==
             {:ok, [%{"Untagged" => "app:1"}]}

    assert_request("DELETE", "/v1.57/images/app:1",
      query: [
        {"force", "true"},
        {"noprune", "true"},
        {"platforms", @arm_json},
        {"platforms", @arm_json}
      ]
    )

    assert_raise APIError, fn -> Image.delete!(client, "app") end
  end

  test "search/3" do
    client = serve([{200, [%{"name" => "postgres"}]}, @not_found])

    assert Image.search(client, "postgres",
             limit: 5,
             filters: %{"is-official" => true, "stars" => 3}
           ) ==
             {:ok, [%{"name" => "postgres"}]}

    assert_request("GET", "/v1.57/images/search",
      query: [
        {"filters", ~s({"is-official":["true"],"stars":["3"]})},
        {"limit", "5"},
        {"term", "postgres"}
      ]
    )

    assert_raise APIError, fn -> Image.search!(client, "a") end
  end

  test "prune/2" do
    result = %{"ImagesDeleted" => nil, "SpaceReclaimed" => 0}
    client = serve([{200, result}, @not_found])

    assert Image.prune(client, filters: [dangling: false]) == {:ok, result}

    assert_request("POST", "/v1.57/images/prune",
      query: [{"filters", ~s({"dangling":["false"]})}]
    )

    assert_raise APIError, fn -> Image.prune!(client) end
  end

  test "commit/3" do
    client = serve([{201, %{"Id" => "sha256:a"}}, @not_found])

    opts = [
      author: "jane",
      changes: ["ENV A=1", "ENV B=2"],
      comment: "c",
      config: %{"Cmd" => ["x"]},
      pause: false,
      repo: "app",
      tag: "1"
    ]

    assert Image.commit(client, "web", opts) == {:ok, %{"Id" => "sha256:a"}}

    assert_request("POST", "/v1.57/commit",
      query: [
        {"author", "jane"},
        {"changes", "ENV A=1"},
        {"changes", "ENV B=2"},
        {"comment", "c"},
        {"container", "web"},
        {"pause", "false"},
        {"repo", "app"},
        {"tag", "1"}
      ],
      body: %{"Cmd" => ["x"]}
    )

    assert_raise APIError, fn -> Image.commit!(client, "web") end
  end

  test "get/3 and stream_get!/3" do
    client =
      serve([
        {:stream, 200, [], ["ta", "r"]},
        @not_found,
        {:stream, 200, [], ["ta", "r"]},
        @not_found
      ])

    assert Image.get(client, "jane/app:1", platforms: [@arm]) == {:ok, "tar"}
    assert_request("GET", "/v1.57/images/jane/app:1/get", query: [{"platform", @arm_json}])
    assert_raise APIError, fn -> Image.get!(client, "app") end

    assert client |> Image.stream_get!("app") |> Enum.join() == "tar"
    assert_raise APIError, fn -> client |> Image.stream_get!("app") |> Stream.run() end
  end

  test "get_all/3 and stream_get_all!/3" do
    client =
      serve([
        {:stream, 200, [], ["ta", "r"]},
        @not_found,
        {:stream, 200, [], ["ta", "r"]},
        @not_found
      ])

    assert Image.get_all(client, ["a:1", "b"]) == {:ok, "tar"}
    assert_request("GET", "/v1.57/images/get", query: [{"names", "a:1"}, {"names", "b"}])
    assert_raise APIError, fn -> Image.get_all!(client, ["a"]) end

    assert client |> Image.stream_get_all!(["a"]) |> Enum.join() == "tar"
    assert_raise APIError, fn -> client |> Image.stream_get_all!(["a"]) |> Stream.run() end
  end

  test "load/3 and stream_load!/3" do
    done = ~s({"stream":"Loaded image: app:1\\n"}\n)
    client = serve([{200, done}, @not_found, {200, done}, @not_found])
    message = %{"stream" => "Loaded image: app:1\n"}

    assert Image.load(client, Stream.map(["ta", "r"], & &1), quiet: true, platforms: [@arm]) ==
             {:ok, [message]}

    assert_request("POST", "/v1.57/images/load",
      query: [{"platform", @arm_json}, {"quiet", "true"}],
      body: "tar",
      headers: [{"content-type", "application/x-tar"}]
    )

    assert_raise APIError, fn -> Image.load!(client, "tar") end
    assert client |> Image.stream_load!("tar") |> Enum.to_list() == [message]
    assert_raise APIError, fn -> client |> Image.stream_load!("tar") |> Stream.run() end
  end

  describe "build/3" do
    test "sends the context and returns the ID of the last stage" do
      output =
        ~s({"stream":"Step 1"}\n{"aux":{"ID":"sha256:a"}}\n{"aux":{"ID":"sha256:b"}}\n{"stream":"Done"}\n)

      client = serve({200, output})

      opts = [
        auth_configs: %{"example.com" => @auth},
        build_args: %{"A" => "1"},
        cache_from: ["app:0"],
        cpu_period: 1,
        cpu_quota: 2,
        cpu_shares: 3,
        cpuset_cpus: "0-1",
        dockerfile: "docker/Dockerfile",
        extra_hosts: ["db:10.0.0.5", "mq:10.0.0.6"],
        force_rm: true,
        labels: %{"app" => "web"},
        memory: 4,
        memory_swap: -1,
        network_mode: "host",
        no_cache: true,
        platform: "linux/arm64",
        pull: true,
        quiet: false,
        rm: false,
        shm_size: 5,
        squash: false,
        tags: ["app:1", "app:latest"],
        target: "release"
      ]

      assert Image.build(client, "tar", opts) == {:ok, "sha256:b"}

      request =
        assert_request("POST", "/v1.57/build",
          query: [
            {"buildargs", ~s({"A":"1"})},
            {"cachefrom", ~s(["app:0"])},
            {"cpuperiod", "1"},
            {"cpuquota", "2"},
            {"cpusetcpus", "0-1"},
            {"cpushares", "3"},
            {"dockerfile", "docker/Dockerfile"},
            {"extrahosts", "db:10.0.0.5"},
            {"extrahosts", "mq:10.0.0.6"},
            {"forcerm", "true"},
            {"labels", ~s({"app":"web"})},
            {"memory", "4"},
            {"memswap", "-1"},
            {"networkmode", "host"},
            {"nocache", "true"},
            {"platform", "linux/arm64"},
            {"pull", "true"},
            {"q", "false"},
            {"rm", "false"},
            {"shmsize", "5"},
            {"squash", "false"},
            {"t", "app:1"},
            {"t", "app:latest"},
            {"target", "release"}
          ],
          body: "tar"
        )

      assert request.headers["x-registry-config"] |> Base.url_decode64!() |> JSON.decode!() ==
               %{"example.com" => @auth}
    end

    test "builds from a URL, and understands a quiet build" do
      client = serve({200, ~s({"stream":"sha256:c\\n"}\n)})

      assert Image.build!(client, nil, remote: "https://example.com/app.git", quiet: true) ==
               "sha256:c"

      assert_request("POST", "/v1.57/build",
        query: [{"q", "true"}, {"remote", "https://example.com/app.git"}]
      )

      assert_raise ArgumentError, fn -> Image.build(client, nil) end

      assert_raise ArgumentError, fn ->
        Image.build(client, "tar", remote: "https://example.com")
      end
    end

    test "reports a step that fails" do
      message = "The command '/bin/sh -c false' returned a non-zero code: 1"
      failure = JSON.encode!(%{"errorDetail" => %{"code" => 1, "message" => message}}) <> "\n"
      client = serve([{200, failure}, {400, %{"message" => "parse error"}}])

      assert Image.build(client, "tar") ==
               {:error, %APIError{message: message, reason: :stream_failed}}

      assert_raise APIError, "parse error", fn -> Image.build!(client, "tar") end
    end
  end

  test "stream_build!/3" do
    client = serve([{200, ~s({"stream":"Step 1"}\n)}, @not_found])

    assert client |> Image.stream_build!("tar", tags: ["a"]) |> Enum.to_list() == [
             %{"stream" => "Step 1"}
           ]

    assert_request("POST", "/v1.57/build", query: [{"t", "a"}], body: "tar")
    assert_raise APIError, fn -> client |> Image.stream_build!("tar") |> Stream.run() end
  end

  test "build_prune/2" do
    result = %{"CachesDeleted" => nil, "SpaceReclaimed" => 0}
    client = serve([{200, result}, @not_found])

    opts = [
      all: true,
      filters: [until: "24h"],
      max_used_space: 1,
      min_free_space: 2,
      reserved_space: 3
    ]

    assert Image.build_prune(client, opts) == {:ok, result}

    assert_request("POST", "/v1.57/build/prune",
      query: [
        {"all", "true"},
        {"filters", ~s({"until":["24h"]})},
        {"max-used-space", "1"},
        {"min-free-space", "2"},
        {"reserved-space", "3"}
      ]
    )

    assert_raise APIError, fn -> Image.build_prune!(client) end
  end

  test "build_prune/2 uses the old name of a parameter for old daemons" do
    client = serve({200, %{}}, api_version: {1, 47})
    assert Image.build_prune(client, reserved_space: 3) == {:ok, %{}}
    assert_request("POST", "/v1.47/build/prune", query: [{"keep-storage", "3"}])
  end

  test "options that an old daemon would ignore are refused" do
    calls = [
      {{1, 46}, &Image.list(&1, manifests: true)},
      {{1, 53}, &Image.list(&1, identity: true)},
      {{1, 47}, &Image.inspect(&1, "a", manifests: true)},
      {{1, 48}, &Image.inspect(&1, "a", platform: @arm)},
      {{1, 54}, &Image.attestations(&1, "a")},
      {{1, 47}, &Image.history(&1, "a", platform: @arm)},
      {{1, 45}, &Image.push(&1, "a", platform: @arm)},
      {{1, 49}, &Image.delete(&1, "a", platforms: [@arm])},
      {{1, 47}, &Image.get(&1, "a", platforms: [@arm])},
      {{1, 51}, &Image.get_all(&1, ["a"], platforms: [@arm, @arm])},
      {{1, 47}, &Image.load(&1, "tar", platforms: [@arm])},
      {{1, 47}, &Image.build_prune(&1, max_used_space: 0)},
      {{1, 47}, &Image.build_prune(&1, min_free_space: 0)}
    ]

    for {{major, minor} = version, call} <- calls do
      client = serve([], api_version: version)
      required = "#{major}.#{minor + 1}"
      assert {:error, %VersionError{required: ^required}} = call.(client)
    end

    client = serve([{200, []}], api_version: {1, 44})
    assert Image.list(client, manifests: false) == {:ok, []}
  end
end
