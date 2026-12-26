defmodule DockerElixir.Integration.ImageTest do
  use ExUnit.Case, async: true

  import DockerElixir.RealDaemon

  alias DockerElixir.APIError
  alias DockerElixir.Image

  @moduletag :docker
  @moduletag :tmp_dir

  setup_all :setup_client

  test "pulls an image", %{client: client} do
    unless image?(client, "hello-world:latest") do
      on_exit(fn -> Image.delete(client, "hello-world:latest") end)
    end

    assert [%{"status" => _status} | _messages] =
             client |> Image.stream_pull!("hello-world") |> Enum.to_list()

    assert {:ok, %{"RepoTags" => tags}} = Image.inspect(client, "hello-world")
    assert "hello-world:latest" in tags
    assert {:error, %APIError{}} = Image.pull(client, "localhost:1/missing")
  end

  test "builds, tags, saves, loads and deletes", %{client: client, tmp_dir: tmp_dir} do
    name = track(client, "#{unique_name()}:1")
    copy = track(client, "localhost:1/a/#{unique_name()}:2")

    dockerfile = """
    FROM #{image()}
    ARG GREETING
    RUN echo "$GREETING" > /greeting
    CMD ["cat", "/greeting"]
    """

    context = tar(%{"Dockerfile" => dockerfile}, tmp_dir)
    opts = [build_args: %{"GREETING" => "hi"}, labels: labels(), tags: [name]]
    assert {:ok, "sha256:" <> _digest = id} = Image.build(client, context, opts)
    config = %{"Image" => name, "Labels" => labels()}
    assert DockerElixir.run(client, config) == {:ok, %{stderr: "", stdout: "hi\n"}}

    assert Image.tag(client, name, copy) == :ok
    assert {:ok, %{"Id" => ^id, "RepoTags" => tags}} = Image.inspect(client, copy)
    assert Enum.sort(tags) == Enum.sort([copy, name])
    assert {:ok, [%{"Id" => ^id} | _layers]} = Image.history(client, name)
    assert {:ok, [%{"Id" => ^id}]} = Image.list(client, filters: %{"reference" => name})
    assert {:error, %APIError{reason: :stream_failed}} = Image.push(client, copy)

    path = Path.join(tmp_dir, "image.tar")

    assert client |> Image.stream_get!(name) |> Stream.into(File.stream!(path)) |> Stream.run() ==
             :ok

    assert {:ok, [_deleted | _]} = Image.delete(client, name)
    assert {:ok, [_deleted | _]} = Image.delete(client, copy)
    assert {:error, %APIError{reason: :not_found}} = Image.inspect(client, name)

    assert {:ok, [%{"stream" => loaded}]} =
             Image.load(client, File.stream!(path, 65_536), quiet: true)

    assert loaded =~ name
    assert image?(client, name)
  end

  test "reports a build that fails", %{client: client, tmp_dir: tmp_dir} do
    context = tar(%{"Dockerfile" => "FROM #{image()}\nRUN exit 7\n"}, tmp_dir)

    assert {:error, %APIError{message: message, reason: :stream_failed}} =
             Image.build(client, context, force_rm: true, labels: labels())

    assert message =~ "returned a non-zero code: 7"
  end

  test "commits and imports", %{client: client, tmp_dir: tmp_dir} do
    [committed, imported] = for _image <- 1..2, do: track(client, "#{unique_name()}:latest")
    container = create_container(client, ["true"])
    changes = [~s(CMD ["echo", "committed"]), "LABEL docker_elixir.test=true"]

    opts = [changes: changes, repo: String.replace_suffix(committed, ":latest", "")]
    assert {:ok, %{"Id" => "sha256:" <> _digest}} = Image.commit(client, container, opts)
    config = %{"Image" => committed, "Labels" => labels()}
    assert DockerElixir.run(client, config) == {:ok, %{stderr: "", stdout: "committed\n"}}

    opts = [
      changes: ["LABEL docker_elixir.test=true"],
      repo: String.replace_suffix(imported, ":latest", ""),
      tag: "latest"
    ]

    assert {:ok, "sha256:" <> _digest = id} =
             Image.import_image(client, tar(%{"a" => "b"}, tmp_dir), opts)

    assert {:ok, %{"Id" => ^id}} = Image.inspect(client, imported)
  end

  defp track(client, name) do
    on_exit(fn -> Image.delete(client, name, force: true) end)
    name
  end
end
