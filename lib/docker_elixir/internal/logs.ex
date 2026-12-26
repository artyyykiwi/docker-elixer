defmodule DockerElixir.Logs do
  @moduledoc false

  # Containers, services and tasks have the same logs endpoint, except for a few options.

  alias DockerElixir.Client
  alias DockerElixir.Options
  alias DockerElixir.Request

  @params [:details, :follow, :since, :stderr, :stdout, :tail, :timestamps, :until]

  @spec options(keyword) :: keyword
  def options(extra) do
    Enum.sort(
      extra ++
        [
          since: Options.timestamp("Only return output since this time."),
          stderr: [type: :boolean, default: true, doc: "Include stderr."],
          stdout: [type: :boolean, default: true, doc: "Include stdout."],
          tail: [
            type: {:or, [:non_neg_integer, {:in, [:all]}]},
            doc: "Only return this many lines from the end. The default is `:all`."
          ],
          timestamps: [type: :boolean, doc: "Start every line with the time it was written."]
        ]
    )
  end

  @spec follow_option(String.t()) :: keyword
  def follow_option(doc), do: [follow: [type: :boolean, doc: doc]]

  @spec details_option :: keyword
  def details_option do
    [details: [type: :boolean, doc: "Start every line with labels that say where it is from."]]
  end

  @spec request(Client.t(), [Request.segment()], keyword) :: Request.t()
  def request(client, segments, opts) do
    if not opts[:stdout] and not opts[:stderr] do
      raise ArgumentError, "at least one of :stdout and :stderr has to be true"
    end

    request =
      client |> Request.new(:get, segments) |> Request.put_query(Keyword.take(opts, @params))

    if opts[:follow], do: Request.put_receive_timeout(request, :infinity), else: request
  end
end
