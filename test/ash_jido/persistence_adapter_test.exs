defmodule AshJido.PersistenceAdapterTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias AshJido.Persistence.Adapter

  alias AshJido.PersistenceAdapterTest.{
    FaultyStore,
    PublicReadStore,
    RaisingDataLayerStore,
    SimpleDataLayerStore,
    StringValueStore
  }

  alias AshJido.Test.PersistenceStore

  defmodule Counter do
    use Jido.Agent, name: "ash_store_contract_counter"

    state do
      schema Jido.Joi.object(%{count: Jido.Joi.integer() |> Jido.Joi.default(0)})
    end
  end

  defmodule FaultInjection do
    @moduledoc false
    use Ash.Resource.Change

    @impl true
    def change(changeset, _opts, _context) do
      case {changeset.action_type, changeset.context[:fault]} do
        {_type, :raise} ->
          raise "injected change failure"

        {_type, :throw} ->
          throw(:injected_change_throw)

        {:create, :error} ->
          Ash.Changeset.add_error(changeset, "injected create failure")

        {:create, :unique} ->
          Ash.Changeset.add_error(changeset, AshJido.PersistenceAdapterTest.UniqueViolation.exception([]))

        {:destroy, :error} ->
          Ash.Changeset.add_error(changeset, "injected destroy failure")

        _other ->
          changeset
      end
    end

    @impl true
    def atomic(changeset, _opts, _context) do
      case changeset.context[:fault] do
        :error -> {:error, "injected update failure"}
        _other -> {:ok, changeset}
      end
    end
  end

  defmodule UniqueViolation do
    @moduledoc false
    use Splode.Error, fields: [], class: :invalid

    def message(_error), do: "duplicate store record"
  end

  defmodule FaultyStore do
    @moduledoc false
    use Ash.Resource,
      domain: AshJido.PersistenceAdapterTest.FaultyDomain,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshJido]

    ets do
      private?(false)
    end

    jido do
      persistence_store()
    end

    preparations do
      prepare fn query, _context ->
        case query.context[:fault] do
          :read_raise -> raise "injected read failure"
          :read_throw -> throw(:injected_read_throw)
          :read_error -> Ash.Query.add_error(query, "injected read failure")
          _other -> query
        end
      end
    end

    changes do
      change AshJido.PersistenceAdapterTest.FaultInjection, on: [:create, :update, :destroy]
    end
  end

  defmodule FaultyDomain do
    @moduledoc false
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource(AshJido.PersistenceAdapterTest.FaultyStore)
    end
  end

  defmodule StringValueStore do
    @moduledoc false
    use Ash.Resource,
      domain: AshJido.PersistenceAdapterTest.FixtureDomain,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshJido]

    attributes do
      attribute(:value, :string, allow_nil?: false, public?: false)
    end

    jido do
      persistence_store()
    end
  end

  defmodule PublicValueStore do
    @moduledoc false
    use Ash.Resource,
      domain: AshJido.PersistenceAdapterTest.FixtureDomain,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshJido]

    attributes do
      attribute(:value, :binary, allow_nil?: false, public?: true)
    end

    jido do
      persistence_store()
    end
  end

  defmodule PublicReadStore do
    @moduledoc false
    use Ash.Resource,
      domain: AshJido.PersistenceAdapterTest.FixtureDomain,
      data_layer: Ash.DataLayer.Ets,
      extensions: [AshJido]

    actions do
      read(:ash_jido_persistence_read, public?: true, primary?: true)
    end

    jido do
      persistence_store()
    end
  end

  defmodule SimpleDataLayerStore do
    @moduledoc false
    use Ash.Resource,
      domain: AshJido.PersistenceAdapterTest.FixtureDomain,
      data_layer: Ash.DataLayer.Simple,
      extensions: [AshJido]

    jido do
      persistence_store()
    end
  end

  defmodule RaisingDataLayer do
    @moduledoc false
    @behaviour Ash.DataLayer

    @impl true
    def can?(_resource, :upsert), do: raise(ArgumentError, "upsert capability probe failed")
    def can?(resource, feature), do: Ash.DataLayer.Ets.can?(resource, feature)

    @impl true
    def resource_to_query(resource, domain), do: Ash.DataLayer.Ets.resource_to_query(resource, domain)
  end

  defmodule RaisingDataLayerStore do
    @moduledoc false
    use Ash.Resource,
      domain: AshJido.PersistenceAdapterTest.FixtureDomain,
      data_layer: AshJido.PersistenceAdapterTest.RaisingDataLayer,
      extensions: [AshJido]

    jido do
      persistence_store()
    end
  end

  defmodule FixtureDomain do
    @moduledoc false
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered?(true)
    end
  end

  setup do
    key = "persistence-#{System.unique_integer([:positive, :monotonic])}"
    {:ok, key: key, opts: [resource: PersistenceStore]}
  end

  test "public Store wraps tokens and rejects an ABA stale writer", %{key: key, opts: opts} do
    assert {:ok, store} = Jido.Persistence.Store.open({Adapter, opts})
    assert :ok = Jido.Persistence.Store.compare_and_swap(store, key, :not_found, "one")
    assert {:ok, "one", {:token, token} = condition} = Jido.Persistence.Store.read(store, key)
    assert :ok = Jido.Persistence.Store.compare_and_swap(store, key, condition, "two")
    assert :ok = Adapter.put(key, "one", opts)
    assert {:ok, "one", {:token, new_token}} = Jido.Persistence.Store.read(store, key)
    refute token == new_token
    assert {:error, :conflict} = Jido.Persistence.Store.compare_and_swap(store, key, condition, "stale")
  end

  test "Jido checkpoints preserve revision conflicts and deletion", %{key: key, opts: opts} do
    store = {Adapter, opts}
    agent = Counter.instantiate!(id: key, state: %{count: 7})

    assert :ok =
             Jido.Persistence.save_agent(store, agent, revision: 1, instance: AshJido, namespace: "ash-jido/u1-test")

    assert {:ok, restored, 1} =
             Jido.Persistence.load_agent_with_revision(store, Counter, key,
               instance: AshJido,
               namespace: "ash-jido/u1-test"
             )

    assert restored.state == agent.state
    changed = %{agent | state: %{count: 8}}

    assert {:error, :conflict} =
             Jido.Persistence.save_agent(store, changed, revision: 1, instance: AshJido, namespace: "ash-jido/u1-test")

    assert :ok = Jido.Persistence.delete_agent(store, Counter, key, instance: AshJido, namespace: "ash-jido/u1-test")

    assert {:error, :deleted} =
             Jido.Persistence.load_agent(store, Counter, key, instance: AshJido, namespace: "ash-jido/u1-test")
  end

  test "the generated store contract is private and valid" do
    assert :ok = AshJido.Persistence.StoreInfo.validate(PersistenceStore)
    assert AshJido.Persistence.StoreInfo.store?(PersistenceStore)

    for field <- [:key, :value, :write_token] do
      assert %{public?: false, allow_nil?: false} = Ash.Resource.Info.attribute(PersistenceStore, field)
    end
  end

  test "missing insert and token compare-and-swap", %{key: key, opts: opts} do
    assert {:error, :not_found} = Adapter.get(key, opts)
    assert :ok = Adapter.compare_and_swap(key, :not_found, "one", opts)
    assert {:error, :conflict} = Adapter.compare_and_swap(key, :not_found, "other", opts)

    assert {:ok, "one", token} = Adapter.get(key, opts)
    assert :ok = Adapter.compare_and_swap(key, {:token, token}, "two", opts)
    assert {:error, :conflict} = Adapter.compare_and_swap(key, {:token, token}, "stale", opts)
    assert {:ok, "two", new_token} = Adapter.get(key, opts)
    refute new_token == token
  end

  test "same-value writes still replace the token", %{key: key, opts: opts} do
    assert :ok = Adapter.compare_and_swap(key, :not_found, "same", opts)
    assert {:ok, "same", token} = Adapter.get(key, opts)
    assert :ok = Adapter.compare_and_swap(key, {:token, token}, "same", opts)
    assert {:ok, "same", next_token} = Adapter.get(key, opts)
    refute next_token == token
  end

  test "byte comparison, maintenance put, and delete", %{key: key, opts: opts} do
    assert :ok = Adapter.compare_and_swap(key, :not_found, "one", opts)
    assert :ok = Adapter.compare_and_swap(key, "one", "two", opts)
    assert {:error, :conflict} = Adapter.compare_and_swap(key, "one", "three", opts)
    assert :ok = Adapter.put(key, "maintenance", opts)
    assert {:ok, "maintenance", _token} = Adapter.get(key, opts)
    assert :ok = Adapter.delete(key, opts)
    assert {:error, :not_found} = Adapter.get(key, opts)
    assert :ok = Adapter.delete(key, opts)
  end

  test "a stale token cannot replace a later write", %{key: key, opts: opts} do
    assert :ok = Adapter.compare_and_swap(key, :not_found, "initial", opts)
    assert {:ok, "initial", token} = Adapter.get(key, opts)
    assert :ok = Adapter.compare_and_swap(key, {:token, token}, "winner", opts)
    assert {:error, :conflict} = Adapter.compare_and_swap(key, {:token, token}, "stale", opts)
  end

  test "adapter options cannot enable authorization", %{opts: opts} do
    assert {:error, message} = Adapter.validate_options(Keyword.put(opts, :authorize?, true))
    assert message =~ "fixed to false"

    assert {:error, {:rejected, rejected}} =
             Adapter.put("key", "value", Keyword.put(opts, :authorize?, true))

    assert rejected =~ "fixed to false"

    invalid_opts = Keyword.put(opts, :authorize?, true)

    assert {:error, {:rejected, _reason}} = Adapter.get("key", invalid_opts)
    assert {:error, {:rejected, _reason}} = Adapter.delete("key", invalid_opts)

    assert {:error, {:rejected, _reason}} =
             Adapter.compare_and_swap("key", :not_found, "value", invalid_opts)
  end

  test "adapter rejects invalid arguments and options", %{opts: opts} do
    assert {:error, ":resource must be a module"} = AshJido.Persistence.StoreInfo.validate("store")
    assert {:error, "resource is not an Ash resource"} = AshJido.Persistence.StoreInfo.validate(String)
    refute AshJido.Persistence.StoreInfo.store?(AshJido.Test.User)

    assert {:error, "options must be a keyword list"} = Adapter.validate_options(%{})
    assert {:error, "requires a :resource module"} = Adapter.validate_options([])
    assert {:error, "options contain an unsupported key"} = Adapter.validate_options(opts ++ [unknown: true])
    assert {:error, ":domain must be a module"} = Adapter.validate_options(opts ++ [domain: "bad"])
    assert :ok = Adapter.validate_options(opts ++ [domain: AshJido.Test.PersistenceDomain])

    assert {:error, {:rejected, :invalid_arguments}} = Adapter.get(:key, opts)
    assert {:error, {:rejected, :invalid_arguments}} = Adapter.put("key", :value, opts)
    assert {:error, {:rejected, :invalid_arguments}} = Adapter.delete(:key, opts)

    assert {:error, {:rejected, :invalid_arguments}} =
             Adapter.compare_and_swap(:key, :not_found, "value", opts)

    assert {:error, {:rejected, :invalid_expected_value}} =
             Adapter.compare_and_swap("key", {:token, ""}, "value", opts)
  end

  describe "store contract validation" do
    test "rejects a store whose value attribute is not binary" do
      assert {:error, "attribute :value must have type :binary"} =
               AshJido.Persistence.StoreInfo.validate(StringValueStore)
    end

    test "rejects a store whose value attribute is public" do
      assert {:error, "attribute :value must be private, non-null, and :binary"} =
               AshJido.Persistence.StoreInfo.validate(PublicValueStore)
    end

    test "rejects a store whose persistence action is public" do
      assert {:error, "private read action :ash_jido_persistence_read is missing"} =
               AshJido.Persistence.StoreInfo.validate(PublicReadStore)

      assert {:error, "private read action :ash_jido_persistence_read is missing"} =
               Adapter.validate_options(resource: PublicReadStore)
    end

    test "rejects a data layer without the required capabilities" do
      assert {:error, "data layer does not support :read"} =
               AshJido.Persistence.StoreInfo.validate(SimpleDataLayerStore)

      assert {:error, {:rejected, "data layer does not support :read"}} =
               Adapter.get("key", resource: SimpleDataLayerStore)
    end

    test "turns exceptions raised while validating into errors" do
      assert {:error, "upsert capability probe failed"} =
               AshJido.Persistence.StoreInfo.validate(RaisingDataLayerStore)
    end

    test "rejects a module that cannot be loaded" do
      assert {:error, "resource is not loaded"} =
               AshJido.Persistence.StoreInfo.validate(AshJido.PersistenceAdapterTest.Missing)
    end
  end

  describe "storage failures" do
    setup do
      handler = "persistence-adapter-test-#{System.unique_integer([:positive])}"

      :ok =
        :telemetry.attach(
          handler,
          [:ash_jido, :persistence, :result],
          &__MODULE__.forward_event/4,
          self()
        )

      on_exit(fn -> :telemetry.detach(handler) end)
    end

    test "get reports read errors without leaking them", %{key: key} do
      assert {:error, :storage_operation_failed} = Adapter.get(key, faulty(:read_error))
    end

    test "get redacts raised and thrown failures and logs them", %{key: key} do
      {result, log} = with_log(fn -> Adapter.get(key, faulty(:read_raise)) end)
      assert result == {:error, {:adapter_failure, :storage_operation_failed}}
      assert log =~ "AshJido persistence get failed unexpectedly"
      refute log =~ "injected read failure"

      assert {:error, {:adapter_failure, :storage_operation_failed}} = Adapter.get(key, faulty(:read_throw))
    end

    test "put reports a failed write as indeterminate", %{key: key} do
      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.put(key, "v", faulty(:error))

      assert_receive {:persistence_event, %{count: 1},
                      %{operation: :put, result: :indeterminate, resource: FaultyStore}}

      assert {:error, :not_found} = Adapter.get(key, faulty(nil))
    end

    test "put reports raised and thrown failures as indeterminate", %{key: key} do
      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.put(key, "v", faulty(:raise))
      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.put(key, "v", faulty(:throw))
    end

    test "insert distinguishes conflicts from other create failures", %{key: key} do
      assert {:error, {:indeterminate, :storage_operation_failed}} =
               Adapter.compare_and_swap(key, :not_found, "v", faulty(:error))

      assert_receive {:persistence_event, _measurements,
                      %{operation: :compare_and_swap, result: :indeterminate, resource: FaultyStore}}

      assert {:error, :conflict} = Adapter.compare_and_swap(key, :not_found, "v", faulty(:unique))

      assert_receive {:persistence_event, _measurements,
                      %{operation: :compare_and_swap, result: :conflict, resource: FaultyStore}}

      assert {:error, :not_found} = Adapter.get(key, faulty(nil))
    end

    test "compare-and-swap reports raised and thrown failures as indeterminate", %{key: key} do
      {result, log} = with_log(fn -> Adapter.compare_and_swap(key, :not_found, "v", faulty(:raise)) end)
      assert result == {:error, {:indeterminate, :storage_operation_failed}}
      assert log =~ "AshJido persistence compare_and_swap failed unexpectedly"
      refute log =~ "injected change failure"

      assert {:error, {:indeterminate, :storage_operation_failed}} =
               Adapter.compare_and_swap(key, :not_found, "v", faulty(:throw))
    end

    test "a failed atomic update is indeterminate and keeps the stored value", %{key: key} do
      assert :ok = Adapter.put(key, "one", faulty(nil))

      assert {:error, {:indeterminate, %{status: :error, error_count: 1}}} =
               Adapter.compare_and_swap(key, "one", "two", faulty(:error))

      assert_receive {:persistence_event, _measurements,
                      %{operation: :compare_and_swap, result: :indeterminate, resource: FaultyStore}}

      assert {:ok, "one", _token} = Adapter.get(key, faulty(nil))
    end

    test "delete reports lookup and destroy failures as indeterminate", %{key: key} do
      assert :ok = Adapter.put(key, "one", faulty(nil))

      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.delete(key, faulty(:read_error))
      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.delete(key, faulty(:error))

      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.delete(key, faulty(:raise))
      assert {:error, {:indeterminate, :storage_operation_failed}} = Adapter.delete(key, faulty(:throw))
      assert {:ok, "one", _token} = Adapter.get(key, faulty(nil))
    end
  end

  # Async modules emit the same event, so forward only this test's events.
  def forward_event(_event, measurements, metadata, test_pid) when test_pid == self(),
    do: send(test_pid, {:persistence_event, measurements, metadata})

  def forward_event(_event, _measurements, _metadata, _test_pid), do: :ok

  defp faulty(fault), do: [resource: FaultyStore, context: %{fault: fault}]
end
