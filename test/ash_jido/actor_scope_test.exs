defmodule AshJido.ActorScopeTest do
  use ExUnit.Case, async: false

  alias AshJido.ActorScope
  alias AshJido.Test.ProtectedResource.Jido.Create

  defmodule Actor do
    use Ash.Resource, data_layer: :embedded

    attributes do
      attribute(:id, :string, primary_key?: true, allow_nil?: false)
    end
  end

  defmodule Resolver do
    @behaviour ActorScope

    @impl true
    def reference(%Actor{id: "blank"}, _context), do: {:ok, %{type: "user", id: ""}}
    def reference(%Actor{id: id}, _context), do: {:ok, %{type: "user", id: id}}
    def reference(_actor, _context), do: {:error, :unknown_actor}

    @impl true
    def resolve_actor(%{type: "user", id: "missing"}, _context), do: {:error, :not_found}
    def resolve_actor(%{type: "user", id: id}, _context), do: {:ok, %Actor{id: id}}
  end

  setup do
    previous = Application.fetch_env(:ash_jido, :actor_resolver)
    Application.put_env(:ash_jido, :actor_resolver, Resolver)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:ash_jido, :actor_resolver, value)
        :error -> Application.delete_env(:ash_jido, :actor_resolver)
      end
    end)
  end

  test "caller_context keeps only a portable actor reference and the tenant" do
    assert {:ok, %{ash: %{actor_ref: %{type: "user", id: "u1"}, tenant: "t1"}} = context} =
             ActorScope.caller_context(%Actor{id: "u1"}, "t1")

    refute Map.has_key?(context.ash, :actor)
    assert {:ok, %{ash: %{}}} = ActorScope.caller_context(nil, nil)
  end

  test "caller_context reports an invalid tenant or actor reference" do
    assert {:error, :invalid_tenant} = ActorScope.caller_context(%Actor{id: "u1"}, :t1)
    assert {:error, :invalid_actor_reference} = ActorScope.caller_context(%Actor{id: "blank"}, nil)
    assert {:error, :invalid_actor_reference} = ActorScope.caller_context(:someone, nil)

    Application.delete_env(:ash_jido, :actor_resolver)
    assert {:error, :invalid_actor_reference} = ActorScope.caller_context(%Actor{id: "u1"}, nil)
  end

  test "a generated Action resolves the reference into the Ash actor" do
    params = %{title: "Referenced", owner_id: "u1"}
    {:ok, context} = ActorScope.caller_context(%Actor{id: "u1"}, nil)

    assert {:ok, %{result: %{title: "Referenced"}}} = Jido.Exec.run(Create, params, context)

    for ref <- [%{type: "user", id: "missing"}, %{type: "user"}, %{type: "user", id: "u1", extra: 1}] do
      assert {:error, %Jido.Error.InternalError{}} =
               Jido.Exec.run(Create, params, %{ash: %{actor_ref: ref}})
    end

    assert {:error, %Jido.Error.InternalError{}} =
             Jido.Exec.run(Create, params, %{ash: %{actor_ref: %{type: "user", id: "u1"}, actor: nil}})
  end
end
