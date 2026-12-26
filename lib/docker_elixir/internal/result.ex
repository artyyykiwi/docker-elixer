defmodule DockerElixir.Result do
  @moduledoc false

  @spec unwrap!(:ok) :: :ok
  @spec unwrap!({:ok, value}) :: value when value: term
  @spec unwrap!({:error, Exception.t()}) :: no_return
  def unwrap!(:ok), do: :ok
  def unwrap!({:ok, value}), do: value
  def unwrap!({:error, exception}), do: raise(exception)
end
