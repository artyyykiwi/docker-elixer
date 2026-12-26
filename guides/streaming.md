# Streaming

Functions named `stream_*!` return a lazy stream, like `File.stream!/1`:

- Nothing is sent until the stream is enumerated, and each enumeration sends a new request.
- Data is read as fast as you use it. A slow consumer slows the daemon down instead of filling the memory.
- The connection closes when the enumeration ends: at the end of the data, after `Enum.take/2`, or on an exception.
- Errors are raised during the enumeration.

## Following logs

```elixir
client
|> DockerElixir.Container.stream_logs!("web", follow: true, tail: 10)
|> Enum.each(fn
  {:stdout, data} -> IO.write(data)
  {:stderr, data} -> IO.write(:stderr, data)
end)
```

This blocks until the container stops. Pieces of output follow the writes of the process, and are not always whole
lines.

## In the background

The library starts no processes. Use one of yours for a stream that runs next to other work. Stopping the process closes
the connection:

```elixir
defmodule MyApp.DockerEvents do
  use Task, restart: :permanent

  def start_link(client), do: Task.start_link(__MODULE__, :run, [client])

  def run(client) do
    client
    |> DockerElixir.System.stream_events!(filters: [type: "container", event: ["die", "oom"]])
    |> Enum.each(&handle_event/1)
  end

  defp handle_event(%{"Action" => action, "Actor" => %{"ID" => id}}) do
    IO.puts("#{id}: #{action}")
  end
end
```

Events that happen while the task restarts are lost. Pass `:since` with the time of the last event to get them.

## Progress

`DockerElixir.Image.pull/3` returns when it is done. `DockerElixir.Image.stream_pull!/3` returns the messages of the
daemon meanwhile. **The pull stops if you stop reading**, so run the stream to its end:

```elixir
client
|> DockerElixir.Image.stream_pull!("postgres:18")
|> Enum.each(fn message -> IO.puts([message["status"], " ", message["progress"] || ""]) end)
```

Pulls, pushes and builds can fail after they have started. The stream raises a `DockerElixir.APIError` with the reason
`:stream_failed` then.

## Large files

Uploads take any enumerable of binaries, and downloads return one. Neither loads the data into memory:

```elixir
backup = File.stream!("backup.tar", 65_536)
:ok = DockerElixir.Container.put_archive(client, "db", "/var/lib/data", backup)

client
|> DockerElixir.Image.stream_get!("app:1.0")
|> Stream.into(File.stream!("app.tar"))
|> Stream.run()
```

## Talking to a process

`DockerElixir.Exec.start/3` and `DockerElixir.Container.attach/3` return a `DockerElixir.Session`, which works in both
directions:

```elixir
{:ok, %{"Id" => id}} =
  DockerElixir.Exec.create(client, "db", %{
    "AttachStderr" => true,
    "AttachStdin" => true,
    "AttachStdout" => true,
    "Cmd" => ["psql", "-U", "postgres"]
  })

{:ok, session} = DockerElixir.Exec.start(client, id)
:ok = DockerElixir.Session.write(session, "SELECT 1;\n")
:ok = DockerElixir.Session.close_write(session)

session |> DockerElixir.Session.stream!() |> Enum.each(fn {_stream, data} -> IO.write(data) end)
{:ok, %{"ExitCode" => 0}} = DockerElixir.Exec.inspect(client, id)
```
