defmodule DockerElixir.Image do
  @moduledoc """
  Pull, build, push and manage images.

      :ok = DockerElixir.Image.pull(client, "postgres:17")
      {:ok, %{"Id" => id}} = DockerElixir.Image.inspect(client, "postgres:17")

  ## Progress

  `pull/3`, `push/3`, `build/3` and `load/3` block until the daemon is done. Each has a variant that
  streams the progress messages instead, such as `stream_pull!/3`. The work happens while the stream
  is enumerated, and stopping early cancels it.

  These operations can fail after the daemon has already answered with a success status. Such a
  failure is a `DockerElixir.APIError` with the reason `:stream_failed`.

  ## Private registries

  Pass credentials as `:auth`, see `t:DockerElixir.auth/0`. The ones that `docker login` stores are not
  read.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.APIError
  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @list_schema NimbleOptions.new!(
                 all: [type: :boolean, doc: "Include intermediate images."],
                 digests: [type: :boolean, doc: "Include the digests as `\"RepoDigests\"`."],
                 filters:
                   Options.filters(
                     "Only return matching images, such as `[reference: \"postgres:*\"]`."
                   ),
                 identity: [
                   type: :boolean,
                   doc:
                     "Include signer and origin in each manifest. Needs `:manifests` and API 1.54."
                 ],
                 manifests: [
                   type: :boolean,
                   doc: "Include the manifest of each platform. Needs API 1.47."
                 ],
                 shared_size: [
                   type: :boolean,
                   doc: "Include the size shared with other images as `\"SharedSize\"`."
                 ]
               )

  @doc """
  Lists local images.

  ## Options

  #{NimbleOptions.docs(@list_schema)}

  ## Examples

      {:ok, images} = DockerElixir.Image.list(client)
      {:ok, unused} = DockerElixir.Image.list(client, filters: [dangling: true])

  """
  @doc since: "0.1.0"
  @spec list(Client.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def list(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @list_schema)

    client
    |> Request.new(:get, ["images", "json"])
    |> Request.require_version(opts[:manifests], {1, 47}, "the :manifests option")
    |> Request.require_version(opts[:identity], {1, 54}, "the :identity option")
    |> Request.put_query([{"shared-size", opts[:shared_size]}])
    |> Request.put_query(Keyword.take(opts, [:all, :digests, :identity, :manifests]))
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `list/2`, but raises on error."
  @doc since: "0.1.0"
  @spec list!(Client.t(), keyword) :: [DockerElixir.json()]
  def list!(client, opts \\ []), do: client |> list(opts) |> Result.unwrap!()

  @pull_schema NimbleOptions.new!(
                 all_tags: [
                   type: :boolean,
                   doc:
                     "Pull every tag of the repository. `image` cannot have a tag or digest then."
                 ],
                 auth: Options.auth("Credentials for the registry."),
                 platform: [
                   type: :string,
                   doc:
                     "Platform to pull, such as `\"linux/arm64\"`. Defaults to that of the daemon."
                 ]
               )

  @doc """
  Pulls an image from a registry.

  Blocks until the image is there. Pulls the tag `latest` if `image` has neither a tag nor a digest.
  Checks for a newer image even if there is a local one.

  Use `stream_pull!/3` to follow the progress.

  ## Options

  #{NimbleOptions.docs(@pull_schema)}

  ## Examples

      :ok = DockerElixir.Image.pull(client, "alpine:3.22")

      auth = %{"username" => "jane", "password" => token, "serveraddress" => "ghcr.io"}
      :ok = DockerElixir.Image.pull(client, "ghcr.io/jane/app", auth: auth)

  """
  @doc since: "0.1.0"
  @spec pull(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def pull(%Client{} = client, image, opts \\ []) when is_binary(image) do
    client |> pull_request(image, opts) |> run_to_end()
  end

  @doc "Same as `pull/3`, but raises on error."
  @doc since: "0.1.0"
  @spec pull!(Client.t(), String.t(), keyword) :: :ok
  def pull!(client, image, opts \\ []), do: client |> pull(image, opts) |> Result.unwrap!()

  @doc """
  Pulls an image and streams the progress.

  Nothing is pulled before the stream is enumerated, and stopping early cancels the pull. The stream
  raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  Takes the same options as `pull/3`.

  ## Examples

      client
      |> DockerElixir.Image.stream_pull!("postgres:17")
      |> Enum.each(fn message -> IO.puts("\#{message["id"]} \#{message["status"]}") end)

  """
  @doc since: "0.1.0"
  @spec stream_pull!(Client.t(), String.t(), keyword) :: Enumerable.t(DockerElixir.json())
  def stream_pull!(%Client{} = client, image, opts \\ []) when is_binary(image) do
    client |> pull_request(image, opts) |> Request.stream!(:json_lines)
  end

  defp pull_request(client, image, opts) do
    opts = NimbleOptions.validate!(opts, @pull_schema)

    client
    |> Request.new(:post, ["images", "create"])
    |> Request.put_query(pull_reference(image, opts[:all_tags]))
    |> Request.put_query(platform: opts[:platform])
    |> Request.put_auth(opts[:auth])
  end

  # Without a tag, the daemon pulls every tag of the repository.
  defp pull_reference(image, all_tags?) do
    case {split_reference(image), all_tags?} do
      {{_name, nil}, true} -> [fromImage: image]
      {_tagged, true} -> raise ArgumentError, "the :all_tags option needs an image without a tag"
      {{_name, nil}, _} -> [fromImage: image, tag: "latest"]
      {_tagged, _} -> [fromImage: image]
    end
  end

  # A colon before the last slash belongs to the port of the registry.
  defp split_reference(image) do
    last_segment = image |> String.split("/") |> List.last()

    cond do
      String.contains?(image, "@") ->
        [name, digest] = String.split(image, "@", parts: 2)
        {name, digest}

      String.contains?(last_segment, ":") ->
        [tag | _name] = image |> String.split(":") |> Enum.reverse()
        {String.replace_suffix(image, ":" <> tag, ""), tag}

      true ->
        {image, nil}
    end
  end

  @import_schema NimbleOptions.new!(
                   changes: [
                     type: {:list, :string},
                     doc:
                       "`Dockerfile` instructions to apply, such as `[\"CMD [\\\"/app\\\"]\"]`."
                   ],
                   message: [type: :string, doc: "Commit message."],
                   platform: [
                     type: :string,
                     doc: "Platform of the image, such as `\"linux/arm64\"`."
                   ],
                   repo: [type: :string, doc: "Name for the image, such as `\"app\"`."],
                   tag: [type: :string, doc: "Tag for the image."]
                 )

  @doc """
  Creates an image with a single layer from the filesystem in a tar archive.

  `source` is the archive, or `{:url, url}` to let the daemon download it. Returns the ID of the new
  image.

  This is for archives from `DockerElixir.Container.export/2`. For ones from `get/3` use `load/3`.

  ## Options

  #{NimbleOptions.docs(@import_schema)}

  ## Examples

      tar = File.stream!("rootfs.tar", 65_536)
      {:ok, id} = DockerElixir.Image.import_image(client, tar, repo: "base", tag: "1.0")

  """
  @doc since: "0.1.0"
  @spec import_image(Client.t(), DockerElixir.body() | {:url, String.t()}, keyword) ::
          {:ok, String.t()} | {:error, DockerElixir.error()}
  def import_image(%Client{} = client, source, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @import_schema)

    request =
      client
      |> Request.new(:post, ["images", "create"])
      |> put_import_source(source)
      |> Request.put_query(opts)

    # The last message has the ID as its status.
    with {:ok, messages} <- Request.collect(request, :json_lines) do
      find_image_id(messages, & &1["status"])
    end
  end

  @doc "Same as `import_image/3`, but raises on error."
  @doc since: "0.1.0"
  @spec import_image!(Client.t(), DockerElixir.body() | {:url, String.t()}, keyword) :: String.t()
  def import_image!(client, source, opts \\ []) do
    client |> import_image(source, opts) |> Result.unwrap!()
  end

  defp put_import_source(request, {:url, url}), do: Request.put_query(request, fromSrc: url)

  defp put_import_source(request, tar) do
    request
    |> Request.put_query(fromSrc: "-")
    |> Request.put_upload(tar, "application/octet-stream")
  end

  @inspect_schema NimbleOptions.new!(
                    manifests: [
                      type: :boolean,
                      doc: """
                      Include the manifest of each platform. Cannot be used with `:platform`. Needs \
                      API 1.48.
                      """
                    ],
                    platform:
                      Options.platform(
                        "Platform to inspect of a multi-platform image. Needs API 1.49."
                      )
                  )

  @doc """
  Returns everything the daemon knows about a local image.

  ## Options

  #{NimbleOptions.docs(@inspect_schema)}

  ## Examples

      {:ok, %{"Config" => %{"Env" => env}}} = DockerElixir.Image.inspect(client, "postgres:17")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, image, opts \\ []) when is_binary(image) do
    opts = NimbleOptions.validate!(opts, @inspect_schema)

    client
    |> Request.new(:get, ["images", {:reference, image}, "json"])
    |> Request.require_version(opts[:manifests], {1, 48}, "the :manifests option")
    |> Request.require_version(opts[:platform], {1, 49}, "the :platform option")
    |> Request.put_query(manifests: opts[:manifests])
    |> Request.put_json_query(platform: opts[:platform])
    |> Request.run_json()
  end

  @doc "Same as `inspect/3`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def inspect!(client, image, opts \\ []), do: client |> inspect(image, opts) |> Result.unwrap!()

  @attestations_schema NimbleOptions.new!(
                         platform:
                           Options.platform(
                             "Platform to look at. Defaults to that of the daemon."
                           ),
                         statement: [
                           type: :boolean,
                           doc: "Include the statements themselves, not only their descriptors."
                         ],
                         types: [
                           type: {:list, :string},
                           doc: """
                           Only return these predicate types, such as \
                           `["https://slsa.dev/provenance/v0.2"]`.
                           """
                         ]
                       )

  @doc """
  Returns the attestations of an image, such as its provenance and SBOM.

  Needs API 1.55 and a daemon that uses the containerd image store. Returns an error with the reason
  `:not_implemented` otherwise.

  ## Options

  #{NimbleOptions.docs(@attestations_schema)}

  ## Examples

      {:ok, attestations} = DockerElixir.Image.attestations(client, "app:latest", statement: true)

  """
  @doc since: "0.1.0"
  @spec attestations(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def attestations(%Client{} = client, image, opts \\ []) when is_binary(image) do
    opts = NimbleOptions.validate!(opts, @attestations_schema)

    client
    |> Request.new(:get, ["images", {:reference, image}, "attestations"])
    |> Request.require_version(true, {1, 55}, "listing attestations")
    |> Request.put_query(statement: opts[:statement], type: opts[:types])
    |> Request.put_json_query(platform: opts[:platform])
    |> Request.run_list()
  end

  @doc "Same as `attestations/3`, but raises on error."
  @doc since: "0.1.0"
  @spec attestations!(Client.t(), String.t(), keyword) :: [DockerElixir.json()]
  def attestations!(client, image, opts \\ []) do
    client |> attestations(image, opts) |> Result.unwrap!()
  end

  @history_schema NimbleOptions.new!(
                    platform:
                      Options.platform(
                        "Platform to look at of a multi-platform image. Needs API 1.48."
                      )
                  )

  @doc """
  Lists the layers of an image, newest first.

  ## Options

  #{NimbleOptions.docs(@history_schema)}

  ## Examples

      {:ok, [%{"CreatedBy" => _command} | _]} = DockerElixir.Image.history(client, "postgres:17")

  """
  @doc since: "0.1.0"
  @spec history(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def history(%Client{} = client, image, opts \\ []) when is_binary(image) do
    opts = NimbleOptions.validate!(opts, @history_schema)

    client
    |> Request.new(:get, ["images", {:reference, image}, "history"])
    |> Request.require_version(opts[:platform], {1, 48}, "the :platform option")
    |> Request.put_json_query(platform: opts[:platform])
    |> Request.run_list()
  end

  @doc "Same as `history/3`, but raises on error."
  @doc since: "0.1.0"
  @spec history!(Client.t(), String.t(), keyword) :: [DockerElixir.json()]
  def history!(client, image, opts \\ []), do: client |> history(image, opts) |> Result.unwrap!()

  @push_schema NimbleOptions.new!(
                 all_tags: [
                   type: :boolean,
                   doc: "Push every local tag of the repository. `image` cannot have a tag then."
                 ],
                 auth: Options.auth("Credentials for the registry."),
                 platform:
                   Options.platform(
                     "Only push this platform of a multi-platform image. Needs API 1.46."
                   )
               )

  @doc """
  Pushes an image to a registry.

  The name of the image says where it goes, so an image for `registry.example.com` has to be named
  `registry.example.com/app`. Use `tag/3` to give it that name. Pushes the tag `latest` if `image` has
  no tag.

  Blocks until the image is there. Use `stream_push!/3` to follow the progress.

  ## Options

  #{NimbleOptions.docs(@push_schema)}

  ## Examples

      :ok = DockerElixir.Image.push(client, "registry.example.com/app:1.0", auth: auth)

  """
  @doc since: "0.1.0"
  @spec push(Client.t(), String.t(), keyword) :: :ok | {:error, DockerElixir.error()}
  def push(%Client{} = client, image, opts \\ []) when is_binary(image) do
    client |> push_request(image, opts) |> run_to_end()
  end

  @doc "Same as `push/3`, but raises on error."
  @doc since: "0.1.0"
  @spec push!(Client.t(), String.t(), keyword) :: :ok
  def push!(client, image, opts \\ []), do: client |> push(image, opts) |> Result.unwrap!()

  @doc """
  Pushes an image and streams the progress.

  Nothing is pushed before the stream is enumerated, and stopping early cancels the push. The stream
  raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  Takes the same options as `push/3`.

  ## Examples

      client
      |> DockerElixir.Image.stream_push!("registry.example.com/app:1.0", auth: auth)
      |> Enum.find_value(& &1["aux"]["Digest"])

  """
  @doc since: "0.1.0"
  @spec stream_push!(Client.t(), String.t(), keyword) :: Enumerable.t(DockerElixir.json())
  def stream_push!(%Client{} = client, image, opts \\ []) when is_binary(image) do
    client |> push_request(image, opts) |> Request.stream!(:json_lines)
  end

  defp push_request(client, image, opts) do
    opts = NimbleOptions.validate!(opts, @push_schema)
    {name, tag} = push_reference(image, opts[:all_tags])

    client
    |> Request.new(:post, ["images", {:reference, name}, "push"])
    |> Request.require_version(opts[:platform], {1, 46}, "the :platform option")
    |> Request.put_query(tag: tag)
    |> Request.put_json_query(platform: opts[:platform])
    # The daemon requires the header, also for registries without authentication.
    |> Request.put_auth(opts[:auth] || %{})
  end

  # The daemon ignores a tag in the name, and pushes every tag without the parameter.
  defp push_reference(image, all_tags?) do
    case {split_reference(image), all_tags?} do
      {{name, nil}, true} -> {name, nil}
      {_tagged, true} -> raise ArgumentError, "the :all_tags option needs an image without a tag"
      {{name, nil}, _} -> {name, "latest"}
      {{name, tag}, _} -> {name, tag}
    end
  end

  @doc """
  Gives an image an additional name.

  `target` is the new name, with an optional tag that defaults to `latest`. If another image has that
  name, it loses it.

  ## Examples

      :ok = DockerElixir.Image.tag(client, "app:latest", "registry.example.com/app:1.0")

  """
  @doc since: "0.1.0"
  @spec tag(Client.t(), String.t(), String.t()) :: :ok | {:error, DockerElixir.error()}
  def tag(%Client{} = client, image, target) when is_binary(image) and is_binary(target) do
    {repo, tag} = split_reference(target)

    client
    |> Request.new(:post, ["images", {:reference, image}, "tag"])
    |> Request.put_query(repo: repo, tag: tag)
    |> Request.run()
  end

  @doc "Same as `tag/3`, but raises on error."
  @doc since: "0.1.0"
  @spec tag!(Client.t(), String.t(), String.t()) :: :ok
  def tag!(client, image, target), do: client |> tag(image, target) |> Result.unwrap!()

  @delete_schema NimbleOptions.new!(
                   force: [
                     type: :boolean,
                     doc:
                       "Delete the image even if a stopped container uses it or it has more names."
                   ],
                   no_prune: [type: :boolean, doc: "Keep parent images without a name."],
                   platforms:
                     Options.platforms(
                       "Only delete these platforms of a multi-platform image. Needs API 1.50."
                     )
                 )

  @doc """
  Deletes a local image.

  If the image has several names, only the given one is removed. Returns a list that says what was
  `"Untagged"` and what was `"Deleted"`, or an error with the reason `:conflict` if a container uses
  the image.

  ## Options

  #{NimbleOptions.docs(@delete_schema)}

  ## Examples

      {:ok, [%{"Untagged" => "app:old"} | _]} = DockerElixir.Image.delete(client, "app:old")

  """
  @doc since: "0.1.0"
  @spec delete(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def delete(%Client{} = client, image, opts \\ []) when is_binary(image) do
    opts = NimbleOptions.validate!(opts, @delete_schema)

    client
    |> Request.new(:delete, ["images", {:reference, image}])
    # An older daemon would delete every platform.
    |> Request.require_version(opts[:platforms], {1, 50}, "the :platforms option")
    |> Request.put_query(force: opts[:force], noprune: opts[:no_prune])
    |> Request.put_json_query(repeat(:platforms, opts[:platforms]))
    |> Request.run_list()
  end

  @doc "Same as `delete/3`, but raises on error."
  @doc since: "0.1.0"
  @spec delete!(Client.t(), String.t(), keyword) :: [DockerElixir.json()]
  def delete!(client, image, opts \\ []), do: client |> delete(image, opts) |> Result.unwrap!()

  @search_schema NimbleOptions.new!(
                   filters:
                     Options.filters(
                       "Only return matching images. Supports `is-official` and `stars`."
                     ),
                   limit: [type: :pos_integer, doc: "Maximum number of results."]
                 )

  @doc """
  Searches for images on Docker Hub.

  ## Options

  #{NimbleOptions.docs(@search_schema)}

  ## Examples

      {:ok, results} =
        DockerElixir.Image.search(client, "postgres", filters: %{"is-official" => true}, limit: 5)

  """
  @doc since: "0.1.0"
  @spec search(Client.t(), String.t(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def search(%Client{} = client, term, opts \\ []) when is_binary(term) do
    opts = NimbleOptions.validate!(opts, @search_schema)

    client
    |> Request.new(:get, ["images", "search"])
    |> Request.put_query(term: term, limit: opts[:limit])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_list()
  end

  @doc "Same as `search/3`, but raises on error."
  @doc since: "0.1.0"
  @spec search!(Client.t(), String.t(), keyword) :: [DockerElixir.json()]
  def search!(client, term, opts \\ []), do: client |> search(term, opts) |> Result.unwrap!()

  @prune_schema NimbleOptions.new!(
                  filters:
                    Options.filters("""
                    Which images to delete. Supports `:dangling`, `:until` and `:label`, and \
                    `"label!"` for images without a label.
                    """)
                )

  @doc """
  Deletes unused images.

  By default, only images without a name are deleted. **With `filters: [dangling: false]`, every image
  that no container uses is deleted.**

  Returns a map with `"ImagesDeleted"`, which is `nil` if there were none, and `"SpaceReclaimed"` in
  bytes.

  ## Options

  #{NimbleOptions.docs(@prune_schema)}

  ## Examples

      {:ok, %{"SpaceReclaimed" => bytes}} = DockerElixir.Image.prune(client)

  """
  @doc since: "0.1.0"
  @spec prune(Client.t(), keyword) :: {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def prune(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @prune_schema)

    client
    |> Request.new(:post, ["images", "prune"])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_json()
  end

  @doc "Same as `prune/2`, but raises on error."
  @doc since: "0.1.0"
  @spec prune!(Client.t(), keyword) :: DockerElixir.json()
  def prune!(client, opts \\ []), do: client |> prune(opts) |> Result.unwrap!()

  @commit_schema NimbleOptions.new!(
                   author: [type: :string, doc: "Author, such as `\"Jane <jane@example.com>\"`."],
                   changes: [
                     type: {:list, :string},
                     doc: "`Dockerfile` instructions to apply, such as `[\"ENV DEBUG=true\"]`."
                   ],
                   comment: [type: :string, doc: "Commit message."],
                   config: [
                     type: {:map, :string, :any},
                     type_doc: "`t:DockerElixir.json/0`",
                     doc: "Container configuration to change, in the format of the API reference."
                   ],
                   pause: [
                     type: :boolean,
                     doc:
                       "Whether to pause the container meanwhile. The daemon defaults to `true`."
                   ],
                   repo: [type: :string, doc: "Name for the image, such as `\"app\"`."],
                   tag: [type: :string, doc: "Tag for the image."]
                 )

  @doc """
  Creates an image from the current state of a container.

  Volumes are not included. Returns a map with the `"Id"` of the image.

  ## Options

  #{NimbleOptions.docs(@commit_schema)}

  ## Examples

      {:ok, %{"Id" => id}} = DockerElixir.Image.commit(client, "web", repo: "web-snapshot")

  """
  @doc since: "0.1.0"
  @spec commit(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def commit(%Client{} = client, container, opts \\ []) when is_binary(container) do
    {config, opts} = opts |> NimbleOptions.validate!(@commit_schema) |> Keyword.pop(:config, %{})

    client
    |> Request.new(:post, ["commit"])
    |> Request.put_query([{:container, container} | opts])
    |> Request.put_json(config)
    |> Request.run_json()
  end

  @doc "Same as `commit/3`, but raises on error."
  @doc since: "0.1.0"
  @spec commit!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def commit!(client, container, opts \\ []) do
    client |> commit(container, opts) |> Result.unwrap!()
  end

  @get_schema NimbleOptions.new!(
                platforms:
                  Options.platforms("""
                  Only include these platforms of a multi-platform image. Needs API 1.48, and 1.52 for \
                  more than one.
                  """)
              )

  @doc """
  Saves an image as a tar archive.

  The archive is loaded into memory. Use `stream_get!/3` for anything but small images. Restore it with
  `load/3`.

  ## Options

  #{NimbleOptions.docs(@get_schema)}

  ## Examples

      {:ok, tar} = DockerElixir.Image.get(client, "hello-world")

  """
  @doc since: "0.1.0"
  @spec get(Client.t(), String.t(), keyword) :: {:ok, binary} | {:error, DockerElixir.error()}
  def get(%Client{} = client, image, opts \\ []) when is_binary(image) do
    client |> get_request(image, opts) |> Request.collect_binary()
  end

  @doc "Same as `get/3`, but raises on error."
  @doc since: "0.1.0"
  @spec get!(Client.t(), String.t(), keyword) :: binary
  def get!(client, image, opts \\ []), do: client |> get(image, opts) |> Result.unwrap!()

  @doc """
  Streams an image as a tar archive.

  Takes the same options as `get/3`. The stream raises `DockerElixir.APIError` or
  `DockerElixir.TransportError` on failure.

  ## Examples

      client
      |> DockerElixir.Image.stream_get!("postgres:17")
      |> Stream.into(File.stream!("postgres.tar"))
      |> Stream.run()

  """
  @doc since: "0.1.0"
  @spec stream_get!(Client.t(), String.t(), keyword) :: Enumerable.t(binary)
  def stream_get!(%Client{} = client, image, opts \\ []) when is_binary(image) do
    client |> get_request(image, opts) |> Request.stream!(:chunks)
  end

  defp get_request(client, image, opts) do
    opts = NimbleOptions.validate!(opts, @get_schema)
    client |> Request.new(:get, ["images", {:reference, image}, "get"]) |> put_platforms(opts)
  end

  @doc """
  Saves several images as one tar archive.

  Layers that the images share are stored once. The archive is loaded into memory, use
  `stream_get_all!/3` to avoid that.

  Takes the same options as `get/3`.

  ## Examples

      {:ok, tar} = DockerElixir.Image.get_all(client, ["app:1.0", "worker:1.0"])

  """
  @doc since: "0.1.0"
  @spec get_all(Client.t(), [String.t()], keyword) ::
          {:ok, binary} | {:error, DockerElixir.error()}
  def get_all(%Client{} = client, images, opts \\ []) when is_list(images) do
    client |> get_all_request(images, opts) |> Request.collect_binary()
  end

  @doc "Same as `get_all/3`, but raises on error."
  @doc since: "0.1.0"
  @spec get_all!(Client.t(), [String.t()], keyword) :: binary
  def get_all!(client, images, opts \\ []),
    do: client |> get_all(images, opts) |> Result.unwrap!()

  @doc """
  Streams several images as one tar archive.

  Takes the same options as `get/3`. The stream raises `DockerElixir.APIError` or
  `DockerElixir.TransportError` on failure.

  ## Examples

      client
      |> DockerElixir.Image.stream_get_all!(["app:1.0", "worker:1.0"])
      |> Stream.into(File.stream!("images.tar"))
      |> Stream.run()

  """
  @doc since: "0.1.0"
  @spec stream_get_all!(Client.t(), [String.t()], keyword) :: Enumerable.t(binary)
  def stream_get_all!(%Client{} = client, images, opts \\ []) when is_list(images) do
    client |> get_all_request(images, opts) |> Request.stream!(:chunks)
  end

  defp get_all_request(client, images, opts) do
    opts = NimbleOptions.validate!(opts, @get_schema)

    client
    |> Request.new(:get, ["images", "get"])
    |> Request.put_query(names: images)
    |> put_platforms(opts)
  end

  @load_schema NimbleOptions.new!(
                 platforms:
                   Options.platforms("""
                   Only load these platforms of a multi-platform image. Needs API 1.48, and 1.52 for \
                   more than one.
                   """),
                 quiet: [type: :boolean, doc: "Leave out the progress messages."]
               )

  @doc """
  Loads images from a tar archive that was made with `get/3` or `docker save`.

  Returns the messages of the daemon. They name the loaded images, as in
  `%{"stream" => "Loaded image: app:1.0\\n"}`.

  ## Options

  #{NimbleOptions.docs(@load_schema)}

  ## Examples

      tar = File.stream!("app.tar", 65_536)
      {:ok, messages} = DockerElixir.Image.load(client, tar, quiet: true)

  """
  @doc since: "0.1.0"
  @spec load(Client.t(), DockerElixir.body(), keyword) ::
          {:ok, [DockerElixir.json()]} | {:error, DockerElixir.error()}
  def load(%Client{} = client, tar, opts \\ []) do
    client |> load_request(tar, opts) |> Request.collect(:json_lines)
  end

  @doc "Same as `load/3`, but raises on error."
  @doc since: "0.1.0"
  @spec load!(Client.t(), DockerElixir.body(), keyword) :: [DockerElixir.json()]
  def load!(client, tar, opts \\ []), do: client |> load(tar, opts) |> Result.unwrap!()

  @doc """
  Loads images from a tar archive and streams the progress.

  The archive is sent when the stream is enumerated. Takes the same options as `load/3`. The stream
  raises `DockerElixir.APIError` or `DockerElixir.TransportError` on failure.

  ## Examples

      client
      |> DockerElixir.Image.stream_load!(File.stream!("app.tar", 65_536))
      |> Enum.each(&IO.inspect/1)

  """
  @doc since: "0.1.0"
  @spec stream_load!(Client.t(), DockerElixir.body(), keyword) ::
          Enumerable.t(DockerElixir.json())
  def stream_load!(%Client{} = client, tar, opts \\ []) do
    client |> load_request(tar, opts) |> Request.stream!(:json_lines)
  end

  defp load_request(client, tar, opts) do
    opts = NimbleOptions.validate!(opts, @load_schema)

    client
    |> Request.new(:post, ["images", "load"])
    |> Request.put_query(quiet: opts[:quiet])
    |> put_platforms(opts)
    |> Request.put_upload(tar)
  end

  @build_schema NimbleOptions.new!(
                  auth_configs: [
                    type: {:map, :string, {:map, :string, :any}},
                    type_doc: "map of registry to `t:DockerElixir.auth/0`",
                    redact: true,
                    doc: """
                    Credentials for the registries that the build pulls from. The key for Docker Hub is \
                    `"https://index.docker.io/v1/"`.
                    """
                  ],
                  build_args: [
                    type: {:map, :string, :string},
                    doc:
                      "Values for `ARG` instructions. They are visible in the image, so do not pass secrets."
                  ],
                  cache_from: [type: {:list, :string}, doc: "Images to use as a cache."],
                  cpu_period: [type: :integer, doc: "Length of a CPU period in microseconds."],
                  cpu_quota: [type: :integer, doc: "CPU time per period in microseconds."],
                  cpu_shares: [type: :integer, doc: "Relative CPU weight."],
                  cpuset_cpus: [type: :string, doc: "CPUs to use, such as `\"0-3\"`."],
                  dockerfile: [
                    type: :string,
                    doc:
                      "Path of the `Dockerfile` in the context. The default is `\"Dockerfile\"`."
                  ],
                  extra_hosts: [
                    type: {:list, :string},
                    doc: "Entries for `/etc/hosts`, such as `[\"db:10.0.0.5\"]`."
                  ],
                  force_rm: [
                    type: :boolean,
                    doc: "Remove intermediate containers even if the build fails."
                  ],
                  labels: [type: {:map, :string, :string}, doc: "Labels for the image."],
                  memory: [type: :integer, doc: "Memory limit in bytes."],
                  memory_swap: [
                    type: :integer,
                    doc: "Limit for memory and swap together in bytes. `-1` means no limit."
                  ],
                  network_mode: [
                    type: :string,
                    doc: "Network for `RUN` instructions, such as `\"host\"` or `\"none\"`."
                  ],
                  no_cache: [type: :boolean, doc: "Run every step again."],
                  platform: [
                    type: :string,
                    doc: "Platform to build for, such as `\"linux/arm64\"`."
                  ],
                  pull: [type: :boolean, doc: "Look for newer base images."],
                  quiet: [type: :boolean, doc: "Leave out the output of the build."],
                  remote: [
                    type: :string,
                    doc: "Git or HTTP URL to use as the context. `context` has to be `nil` then."
                  ],
                  rm: [
                    type: :boolean,
                    doc: "Remove intermediate containers. The daemon defaults to `true`."
                  ],
                  shm_size: [type: :pos_integer, doc: "Size of `/dev/shm` in bytes."],
                  squash: [
                    type: :boolean,
                    doc: "Merge the new layers into one. Only works on experimental daemons."
                  ],
                  tags: [
                    type: {:list, :string},
                    doc: "Names for the image, such as `[\"app:latest\", \"app:1.0\"]`."
                  ],
                  target: [type: :string, doc: "Stage of the `Dockerfile` to build."]
                )

  @doc """
  Builds an image and returns its ID.

  `context` is a tar archive with the `Dockerfile` and the files that it needs. Use `nil` together
  with the `:remote` option.

  This uses the classic builder, which Docker has deprecated in favour of BuildKit. `Dockerfile`
  features that need BuildKit, such as `RUN --mount`, do not work.

  Blocks until the image is built. **A step that prints nothing for longer than the receive timeout
  of the client, 60 seconds by default, fails the build.** Raise it for slow builds, see
  `DockerElixir.Client`. Use `stream_build!/3` to follow the output.

  ## Options

  #{NimbleOptions.docs(@build_schema)}

  ## Examples

      files = [{~c"Dockerfile", "FROM alpine\\nCOPY app.sh /\\n"}, {~c"app.sh", "echo hello"}]
      :ok = :erl_tar.create("context.tar", files)

      {:ok, "sha256:" <> _} =
        DockerElixir.Image.build(client, File.stream!("context.tar", 65_536), tags: ["app:latest"])

  """
  @doc since: "0.1.0"
  @spec build(Client.t(), DockerElixir.body() | nil, keyword) ::
          {:ok, String.t()} | {:error, DockerElixir.error()}
  def build(%Client{} = client, context, opts \\ []) do
    request = build_request(client, context, opts)

    # Each stage reports an ID, and the last one is the image. A quiet build only prints it.
    with {:ok, messages} <- Request.collect(request, :json_lines) do
      find_image_id(messages, &(get_in(&1, ["aux", "ID"]) || &1["stream"]))
    end
  end

  @doc "Same as `build/3`, but raises on error."
  @doc since: "0.1.0"
  @spec build!(Client.t(), DockerElixir.body() | nil, keyword) :: String.t()
  def build!(client, context, opts \\ []), do: client |> build(context, opts) |> Result.unwrap!()

  @doc """
  Builds an image and streams the output.

  The build starts when the stream is enumerated, and stopping early cancels it. Output is in
  `"stream"`, and the ID of the image in `"aux"`. The stream raises `DockerElixir.APIError` or
  `DockerElixir.TransportError` on failure.

  Takes the same options as `build/3`, and has the same limits.

  ## Examples

      client
      |> DockerElixir.Image.stream_build!(context, tags: ["app:latest"])
      |> Enum.each(fn message -> IO.write(message["stream"] || "") end)

  """
  @doc since: "0.1.0"
  @spec stream_build!(Client.t(), DockerElixir.body() | nil, keyword) ::
          Enumerable.t(DockerElixir.json())
  def stream_build!(%Client{} = client, context, opts \\ []) do
    client |> build_request(context, opts) |> Request.stream!(:json_lines)
  end

  defp build_request(client, context, opts) do
    opts = NimbleOptions.validate!(opts, @build_schema)

    if context == nil != Keyword.has_key?(opts, :remote) do
      raise ArgumentError, "expected either a context or the :remote option"
    end

    request =
      client
      |> Request.new(:post, ["build"])
      |> Request.put_query(
        cpuperiod: opts[:cpu_period],
        cpuquota: opts[:cpu_quota],
        cpusetcpus: opts[:cpuset_cpus],
        cpushares: opts[:cpu_shares],
        dockerfile: opts[:dockerfile],
        extrahosts: opts[:extra_hosts],
        forcerm: opts[:force_rm],
        memory: opts[:memory],
        memswap: opts[:memory_swap],
        networkmode: opts[:network_mode],
        nocache: opts[:no_cache],
        platform: opts[:platform],
        pull: opts[:pull],
        q: opts[:quiet],
        remote: opts[:remote],
        rm: opts[:rm],
        shmsize: opts[:shm_size],
        squash: opts[:squash],
        t: opts[:tags],
        target: opts[:target]
      )
      |> Request.put_json_query(
        buildargs: opts[:build_args],
        cachefrom: opts[:cache_from],
        labels: opts[:labels]
      )
      |> Request.put_auth(opts[:auth_configs], "x-registry-config")

    if context, do: Request.put_upload(request, context), else: request
  end

  @build_prune_schema NimbleOptions.new!(
                        all: [type: :boolean, doc: "Delete every kind of cache record."],
                        filters:
                          Options.filters(
                            "Only delete matching records, such as `[until: \"24h\"]`."
                          ),
                        max_used_space: [
                          type: :non_neg_integer,
                          doc:
                            "Delete records until the cache is not larger than this, in bytes. Needs API 1.48."
                        ],
                        min_free_space: [
                          type: :non_neg_integer,
                          doc:
                            "Delete records until this many bytes are free on the disk. Needs API 1.48."
                        ],
                        reserved_space: [
                          type: :non_neg_integer,
                          doc: "Always keep this many bytes of cache."
                        ]
                      )

  @doc """
  Deletes the build cache.

  **Later builds have to run every step again.** Returns a map with `"CachesDeleted"`, which is `nil`
  if there were none, and `"SpaceReclaimed"` in bytes.

  ## Options

  #{NimbleOptions.docs(@build_prune_schema)}

  ## Examples

      {:ok, %{"SpaceReclaimed" => bytes}} =
        DockerElixir.Image.build_prune(client, filters: [until: "24h"])

  """
  @doc since: "0.1.0"
  @spec build_prune(Client.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def build_prune(%Client{} = client, opts \\ []) do
    opts = NimbleOptions.validate!(opts, @build_prune_schema)

    # The parameter got a new name in 1.48, and older daemons ignore the new one.
    reserved_space = if client.api_version < {1, 48}, do: "keep-storage", else: "reserved-space"

    client
    |> Request.new(:post, ["build", "prune"])
    |> Request.require_version(opts[:max_used_space], {1, 48}, "the :max_used_space option")
    |> Request.require_version(opts[:min_free_space], {1, 48}, "the :min_free_space option")
    |> Request.put_query([
      {"all", opts[:all]},
      {"max-used-space", opts[:max_used_space]},
      {"min-free-space", opts[:min_free_space]},
      {reserved_space, opts[:reserved_space]}
    ])
    |> Request.put_json_query(filters: opts[:filters])
    |> Request.run_json()
  end

  @doc "Same as `build_prune/2`, but raises on error."
  @doc since: "0.1.0"
  @spec build_prune!(Client.t(), keyword) :: DockerElixir.json()
  def build_prune!(client, opts \\ []), do: client |> build_prune(opts) |> Result.unwrap!()

  # The daemon reports failures as messages, so all of them have to be read.
  defp run_to_end(request) do
    with {:ok, _messages} <- Request.collect(request, :json_lines), do: :ok
  end

  defp put_platforms(request, opts) do
    platforms = opts[:platforms] || []
    several? = match?([_, _ | _], platforms)

    request
    |> Request.require_version(platforms, {1, 48}, "the :platforms option")
    |> Request.require_version(several?, {1, 52}, "the :platforms option with several platforms")
    |> Request.put_json_query(repeat(:platform, platforms))
  end

  defp repeat(name, values), do: for(value <- values || [], do: {name, value})

  defp find_image_id(messages, fetch) do
    messages
    |> Enum.map(fetch)
    |> Enum.filter(&match?("sha256:" <> _digest, &1))
    |> List.last()
    |> case do
      nil -> {:error, APIError.from_stream("the daemon did not report an image ID")}
      id -> {:ok, String.trim(id)}
    end
  end
end
