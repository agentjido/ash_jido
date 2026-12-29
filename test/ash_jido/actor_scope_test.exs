defmodule AshJido.ActorScopeTest do
  use ExUnit.Case, async: true

  alias AshJido.ActorScope
  alias AshJido.Test.Actor
  alias AshJido.Test.ProtectedResource.Jido.Create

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

defmodule AshJido.ActorScopeUnconfiguredTest do
  # Removes the suite-wide resolver, so it runs after the async modules.
  use ExUnit.Case, async: false

  test "caller_context reports an invalid actor reference without a resolver" do
    resolver = Application.fetch_env!(:ash_jido, :actor_resolver)
    Application.delete_env(:ash_jido, :actor_resolver)
    on_exit(fn -> Application.put_env(:ash_jido, :actor_resolver, resolver) end)

    assert {:error, :invalid_actor_reference} =
             AshJido.ActorScope.caller_context(%AshJido.Test.Actor{id: "u1"}, nil)
  end
end
