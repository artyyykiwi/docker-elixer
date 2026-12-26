defmodule DockerElixir.Client do
  @moduledoc """
  The address of a daemon and how to talk to it.

  Create one with `DockerElixir.connect/1` and pass it as the first argument to every other function.

  A client is plain data. It holds no process and no open connection, so it can be stored, shared between processes and
  used by many of them at the same time. Every request opens its own connection.

  ## Timeouts

  `:receive_timeout` is how long to wait, in milliseconds, for the *next* piece of a response. It is not a limit on the
  whole request. Calls that are expected to be silent, such as `DockerElixir.Container.wait/3` and streams that follow,
  ignore it.

  Change it for a single call by changing the struct:

      patient = %{client | receive_timeout: :infinity}
      {:ok, image_id} = DockerElixir.Image.build(patient, context, tags: ["app:latest"])

  """

  # The TLS options can hold key material and the paths to it.
  @derive {Inspect, except: [:tls]}
  defstruct [:api_version, :endpoint, connect_timeout: 5_000, receive_timeout: 60_000, tls: []]

  @typedoc "Where the daemon listens."
  @type endpoint ::
          {:unix, Path.t()}
          | {:tcp, String.t(), :inet.port_number()}
          | {:tls, String.t(), :inet.port_number()}

  @typedoc "An API version as a pair of integers. `{1, 57}` is version 1.57."
  @type version :: {non_neg_integer, non_neg_integer}

  @typedoc """
  A client.

  `:api_version` is the version negotiated with the daemon. `:tls` is only used with a `:tls` endpoint, and is left out
  when a client is inspected.
  """
  @type t :: %__MODULE__{
          api_version: version | nil,
          connect_timeout: timeout,
          endpoint: endpoint,
          receive_timeout: timeout,
          tls: keyword
        }

  @doc false
  @spec format_endpoint(endpoint) :: String.t()
  def format_endpoint({:unix, path}), do: "unix://#{path}"
  def format_endpoint({:tcp, host, port}), do: "tcp://#{bracket_ipv6(host)}:#{port}"
  def format_endpoint({:tls, host, port}), do: "tcp://#{bracket_ipv6(host)}:#{port}"

  @doc false
  @spec format_version(version) :: String.t()
  def format_version({major, minor}), do: "#{major}.#{minor}"

  @doc false
  @spec parse_version(String.t()) :: {:ok, version} | :error
  def parse_version(string) do
    with [major, minor] <- String.split(string, "."),
         {major, ""} when major >= 0 <- Integer.parse(major),
         {minor, ""} when minor >= 0 <- Integer.parse(minor) do
      {:ok, {major, minor}}
    else
      _not_a_version -> :error
    end
  end

  defp bracket_ipv6(host) do
    if String.contains?(host, ":"), do: "[#{host}]", else: host
  end
end
