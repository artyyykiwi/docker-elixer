defmodule DockerElixir.TransportError do
  @moduledoc """
  The daemon could not be reached, or the connection to it failed.

  ## Fields

    * `:reason` - why it failed: `:timeout`, `:closed`, a POSIX code such as `:enoent`, `:eacces` or `:econnrefused`, or
      another term for TLS and protocol failures.
    * `:endpoint` - the address of the daemon, such as `"unix:///var/run/docker.sock"`.
    * `:message` - a description of both.

  For a local daemon, `:enoent` usually means that Docker is not running, and `:eacces` that the current user may not
  open its socket.
  """

  defexception [:endpoint, :message, :reason]

  @typedoc "A connection failure."
  @type t :: %__MODULE__{endpoint: String.t(), message: String.t(), reason: term}

  @doc false
  @spec new(String.t(), term, String.t()) :: t
  def new(endpoint, reason, detail) do
    %__MODULE__{
      endpoint: endpoint,
      message: "request to the Docker daemon at #{endpoint} failed: #{detail}",
      reason: reason
    }
  end
end
