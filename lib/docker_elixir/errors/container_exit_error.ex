defmodule DockerElixir.ContainerExitError do
  @moduledoc """
  A container started by `DockerElixir.run/3` ended with a non-zero exit code.

  ## Fields

    * `:exit_code` - the exit code of the container.
    * `:stdout` and `:stderr` - everything the container wrote.

  The message holds the exit code but not the output, which can be long or sensitive.
  """

  defexception [:exit_code, stderr: "", stdout: ""]

  @typedoc "A container that failed."
  @type t :: %__MODULE__{exit_code: integer, stderr: binary, stdout: binary}

  @impl Exception
  def message(%__MODULE__{exit_code: exit_code}), do: "container exited with code #{exit_code}"
end
