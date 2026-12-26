defmodule DockerElixir.Distribution do
  @moduledoc """
  Look up images in a registry without pulling them.
  """

  import Kernel, except: [inspect: 2]

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request
  alias DockerElixir.Result

  @inspect_schema NimbleOptions.new!(auth: Options.auth("Credentials for the registry."))

  @doc """
  Returns the digest of an image in a registry, and the platforms it is available for.

  The daemon asks the registry. An image that does not exist gives an error with the reason
  `:unauthorized` or `:forbidden`, because registries do not tell the difference.

  ## Options

  #{NimbleOptions.docs(@inspect_schema)}

  ## Examples

      {:ok, %{"Descriptor" => %{"digest" => digest}, "Platforms" => platforms}} =
        DockerElixir.Distribution.inspect(client, "alpine:3.22")

  """
  @doc since: "0.1.0"
  @spec inspect(Client.t(), String.t(), keyword) ::
          {:ok, DockerElixir.json()} | {:error, DockerElixir.error()}
  def inspect(%Client{} = client, image, opts \\ []) when is_binary(image) do
    opts = NimbleOptions.validate!(opts, @inspect_schema)

    client
    |> Request.new(:get, ["distribution", {:reference, image}, "json"])
    |> Request.put_auth(opts[:auth])
    |> Request.run_json()
  end

  @doc "Same as `inspect/3`, but raises on error."
  @doc since: "0.1.0"
  @spec inspect!(Client.t(), String.t(), keyword) :: DockerElixir.json()
  def inspect!(client, image, opts \\ []), do: client |> inspect(image, opts) |> Result.unwrap!()
end
