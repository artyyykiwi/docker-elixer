defmodule DockerElixir.RealDaemon do
  @moduledoc false

  import ExUnit.Callbacks, only: [on_exit: 1]

  alias DockerElixir.APIError
  alias DockerElixir.Client
  alias DockerElixir.Container
  alias DockerElixir.Image

  @image "busybox:stable"
  @label "docker_elixir.test"

  @doc "Connects to the daemon of the environment, and pulls the image that the tests use if it is missing."
  @spec setup_client(map) :: [client: Client.t()]
  def setup_client(_context) do
    client = DockerElixir.connect!()
    unless image?(client, @image), do: :ok = Image.pull!(client, @image)
    [client: client]
  end

  @spec image() :: String.t()
  def image, do: @image

  @spec labels() :: %{String.t() => String.t()}
  def labels, do: %{@label => "true"}

  @doc "Limits a call to what the tests have created."
  @spec label_filter() :: DockerElixir.filters()
  def label_filter, do: %{"label" => "#{@label}=true"}

  @doc "Returns a name that nothing else on the daemon has."
  @spec unique_name() :: String.t()
  def unique_name do
    suffix = 6 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)
    "docker-elixir-test-#{suffix}"
  end

  @doc "Creates a labeled container that is deleted after the test."
  @spec create_container(Client.t(), [String.t()], DockerElixir.json()) :: String.t()
  def create_container(client, command, config \\ %{}) do
    config = Map.merge(%{"Image" => @image, "Cmd" => command, "Labels" => labels()}, config)
    %{"Id" => id} = Container.create!(client, config, name: unique_name())
    on_exit(fn -> delete_container(client, id) end)
    id
  end

  @spec start_container(Client.t(), [String.t()], DockerElixir.json()) :: String.t()
  def start_container(client, command, config \\ %{}) do
    id = create_container(client, command, config)
    :ok = Container.start!(client, id)
    id
  end

  @spec image?(Client.t(), String.t()) :: boolean
  def image?(client, image), do: match?({:ok, _image}, Image.inspect(client, image))

  @doc "Packs files into a tar archive."
  @spec tar(%{String.t() => iodata}, Path.t()) :: binary
  def tar(files, dir) do
    path = Path.join(dir, "#{unique_name()}.tar")
    entries = for {name, data} <- files, do: {to_charlist(name), IO.iodata_to_binary(data)}
    :ok = :erl_tar.create(to_charlist(path), entries)
    File.read!(path)
  end

  @doc "Reads the files in a tar archive."
  @spec untar(binary) :: %{String.t() => binary}
  def untar(tar) do
    {:ok, entries} = :erl_tar.extract({:binary, tar}, [:memory])
    Map.new(entries, fn {name, data} -> {to_string(name), data} end)
  end

  defp delete_container(client, id) do
    case Container.delete(client, id, force: true, volumes: true) do
      :ok -> :ok
      {:error, %APIError{reason: :not_found}} -> :ok
    end
  end
end
