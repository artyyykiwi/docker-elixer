defmodule DockerElixir.PublicAPITest do
  use ExUnit.Case, async: true

  {:ok, modules} = :application.get_key(:docker_elixir, :modules)

  # Modules without documentation are internal.
  @documented (for module <- modules,
                   {:docs_v1, _, _, _, %{"en" => _doc}, _, docs} <- [Code.fetch_docs(module)] do
                 {module, docs}
               end)

  # These cannot fail, or return no exception.
  @plain [
    {DockerElixir.Client, :format_version, 1},
    {DockerElixir.Client, :parse_version, 1},
    {DockerElixir.Session, :close, 1}
  ]

  test "finds the public modules" do
    modules = for {module, _docs} <- @documented, do: module
    assert DockerElixir in modules
    assert DockerElixir.Container in modules
    refute DockerElixir.Request in modules
  end

  test "every function has documentation, a version and a spec" do
    for {module, docs} <- @documented,
        {:ok, specs} = Code.Typespec.fetch_specs(module),
        {{:function, name, arity}, _, _, doc, metadata} <- docs,
        doc != :hidden,
        not exception_callback?(module, name) do
      function = Exception.format_mfa(module, name, arity)
      assert %{"en" => _text} = doc, "#{function} has no documentation"
      assert %{since: _version} = metadata, "#{function} has no @doc since"
      assert List.keymember?(specs, {name, arity}, 0), "#{function} has no @spec"
    end
  end

  test "every function has a variant that raises" do
    for {module, docs} <- @documented,
        functions = for({{:function, name, arity}, _, _, %{}, _} <- docs, do: {name, arity}),
        {name, arity} <- functions,
        {module, name, arity} not in @plain,
        not String.ends_with?(to_string(name), "!") do
      function = Exception.format_mfa(module, name, arity)
      assert {:"#{name}!", arity} in functions, "#{function} has no variant that raises"
    end
  end

  defp exception_callback?(module, name) do
    function_exported?(module, :exception, 1) and name in [:exception, :message]
  end
end
