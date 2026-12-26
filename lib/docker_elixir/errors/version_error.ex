defmodule DockerElixir.VersionError do
  @moduledoc """
  The API version in use does not support what was asked.

  `DockerElixir.connect/1` returns it when the daemon is too old. Other functions return it when an option or an
  operation needs a newer API than the client negotiated. An older daemon would ignore such an option without a word,
  so the request is not sent.

  ## Fields

    * `:version` - the API version in use, such as `"1.47"`.
    * `:required` - the lowest version that works.
    * `:message` - a description that names the feature.

  """

  defexception [:message, :required, :version]

  @typedoc "An API version that is too old or not supported."
  @type t :: %__MODULE__{message: String.t(), required: String.t(), version: String.t()}
end
