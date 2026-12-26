defmodule DockerElixir.Options do
  @moduledoc false

  # Option types shared by several schemas. Each function returns the value of one schema key.

  @spec auth(String.t()) :: keyword
  def auth(doc) do
    [type: {:map, :string, :any}, type_doc: "`t:DockerElixir.auth/0`", redact: true, doc: doc]
  end

  @spec filters(String.t()) :: keyword
  def filters(doc) do
    [
      type: {:custom, __MODULE__, :validate_filters, []},
      type_doc: "`t:DockerElixir.filters/0`",
      doc: doc
    ]
  end

  @spec platform(String.t()) :: keyword
  def platform(doc) do
    [type: {:map, :string, :any}, type_doc: "`t:DockerElixir.platform/0`", doc: doc]
  end

  @spec platforms(String.t()) :: keyword
  def platforms(doc) do
    [
      type: {:list, {:map, :string, :any}},
      type_doc: "list of `t:DockerElixir.platform/0`",
      doc: doc
    ]
  end

  @spec timestamp(String.t()) :: keyword
  def timestamp(doc) do
    [
      type: {:custom, __MODULE__, :validate_timestamp, []},
      type_doc: "`t:DockerElixir.timestamp/0`",
      doc: doc
    ]
  end

  @doc false
  @spec validate_filters(term) :: {:ok, %{String.t() => [String.t()]}} | {:error, String.t()}
  def validate_filters(filters) when is_map(filters) or is_list(filters) do
    {:ok,
     Map.new(filters, fn {name, values} -> {filter_string(name), filter_strings(values)} end)}
  rescue
    _invalid in [ArgumentError, FunctionClauseError] -> filters_error(filters)
  end

  def validate_filters(filters), do: filters_error(filters)

  @doc false
  @spec validate_timestamp(term) :: {:ok, String.t()} | {:error, String.t()}
  def validate_timestamp(seconds) when is_integer(seconds), do: {:ok, Integer.to_string(seconds)}

  def validate_timestamp(%DateTime{} = datetime) do
    microseconds = DateTime.to_unix(datetime, :microsecond)
    seconds = Integer.floor_div(microseconds, 1_000_000)

    fraction =
      microseconds |> Integer.mod(1_000_000) |> Integer.to_string() |> String.pad_leading(6, "0")

    {:ok, "#{seconds}.#{fraction}"}
  end

  def validate_timestamp(other) do
    {:error, "expected a Unix timestamp in seconds or a DateTime, got: #{inspect(other)}"}
  end

  defp filter_strings(values) when is_list(values), do: Enum.map(values, &filter_string/1)
  defp filter_strings(value), do: [filter_string(value)]

  defp filter_string(value) when is_binary(value), do: value
  defp filter_string(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp filter_string(value) when is_integer(value), do: Integer.to_string(value)

  defp filters_error(filters) do
    {:error,
     "expected a map or keyword list of filter names to one or more values, got: #{inspect(filters)}"}
  end
end
