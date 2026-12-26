defmodule DockerElixir.ConfigError do
  @moduledoc """
  The settings that say how to reach the daemon cannot be used.

  `DockerElixir.connect/1` returns it for an unsupported `DOCKER_HOST`, a context that does not exist, an unreadable
  `config.json` or missing TLS files. The `:message` field says which one it was.
  """

  defexception [:message]

  @typedoc "An unusable connection setting."
  @type t :: %__MODULE__{message: String.t()}
end
