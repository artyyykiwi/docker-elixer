defmodule DockerElixir.APIError do
  @moduledoc """
  The daemon received the request and reported a failure.

  ## Fields

    * `:status` - the HTTP status code. It is `nil` when the daemon had already answered with a success status and
      reported the failure later, inside the response. Pulls, pushes and builds do this.
    * `:message` - the message from the daemon.
    * `:reason` - the status as an atom, for pattern matching. See `t:reason/0`.

  ## Examples

      case DockerElixir.Container.inspect(client, "web") do
        {:ok, container} -> container["State"]["Status"]
        {:error, %DockerElixir.APIError{reason: :not_found}} -> "missing"
      end

  """

  @reasons %{
    400 => :bad_request,
    401 => :unauthorized,
    403 => :forbidden,
    404 => :not_found,
    409 => :conflict,
    500 => :server_error,
    501 => :not_implemented,
    503 => :unavailable
  }

  defexception [:message, :reason, :status]

  @typedoc """
  The kind of failure.

  `:stream_failed` marks a failure reported after a success status. Any status without a name of its own is `:unknown`.
  """
  @type reason ::
          :bad_request
          | :conflict
          | :forbidden
          | :not_found
          | :not_implemented
          | :server_error
          | :stream_failed
          | :unauthorized
          | :unavailable
          | :unknown

  @typedoc "An error reported by the daemon."
  @type t :: %__MODULE__{message: String.t(), reason: reason, status: pos_integer | nil}

  @doc false
  @spec from_response(pos_integer, binary) :: t
  def from_response(status, body) do
    reason = Map.get(@reasons, status, :unknown)
    %__MODULE__{message: response_message(status, reason, body), reason: reason, status: status}
  end

  @doc false
  @spec from_stream(String.t()) :: t
  def from_stream(message) do
    %__MODULE__{message: String.trim(message), reason: :stream_failed}
  end

  defp response_message(status, reason, body) do
    case JSON.decode(body) do
      {:ok, %{"message" => message}} when is_binary(message) -> message
      _not_docker_json -> plain_message(status, reason, String.trim(body))
    end
  end

  # HEAD responses have no body, and errors from a hijacked endpoint are plain text.
  defp plain_message(status, reason, ""),
    do: "the daemon answered with status #{status} (#{reason})"

  defp plain_message(_status, _reason, text), do: text
end
