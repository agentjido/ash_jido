# Fixtures for AshJido.PersistenceAdapterTest. They live in test/support so Mix compiles
# them once instead of on every test run.
defmodule AshJido.PersistenceAdapterTest.Counter do
  @moduledoc false
  use Jido.Agent, name: "ash_store_contract_counter"

  state do
    schema Jido.Joi.object(%{count: Jido.Joi.integer() |> Jido.Joi.default(0)})
  end
end

defmodule AshJido.PersistenceAdapterTest.FaultInjection do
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

defmodule AshJido.PersistenceAdapterTest.UniqueViolation do
  @moduledoc false
  use Splode.Error, fields: [], class: :invalid

  def message(_error), do: "duplicate store record"
end

defmodule AshJido.PersistenceAdapterTest.FaultyStore do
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

defmodule AshJido.PersistenceAdapterTest.FaultyDomain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(AshJido.PersistenceAdapterTest.FaultyStore)
  end
end

defmodule AshJido.PersistenceAdapterTest.StringValueStore do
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

defmodule AshJido.PersistenceAdapterTest.PublicValueStore do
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

defmodule AshJido.PersistenceAdapterTest.PublicReadStore do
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

defmodule AshJido.PersistenceAdapterTest.SimpleDataLayerStore do
  @moduledoc false
  use Ash.Resource,
    domain: AshJido.PersistenceAdapterTest.FixtureDomain,
    data_layer: Ash.DataLayer.Simple,
    extensions: [AshJido]

  jido do
    persistence_store()
  end
end

defmodule AshJido.PersistenceAdapterTest.RaisingDataLayer do
  @moduledoc false
  @behaviour Ash.DataLayer

  @impl true
  def can?(_resource, :upsert), do: raise(ArgumentError, "upsert capability probe failed")
  def can?(resource, feature), do: Ash.DataLayer.Ets.can?(resource, feature)

  @impl true
  def resource_to_query(resource, domain), do: Ash.DataLayer.Ets.resource_to_query(resource, domain)
end

defmodule AshJido.PersistenceAdapterTest.RaisingDataLayerStore do
  @moduledoc false
  use Ash.Resource,
    domain: AshJido.PersistenceAdapterTest.FixtureDomain,
    data_layer: AshJido.PersistenceAdapterTest.RaisingDataLayer,
    extensions: [AshJido]

  jido do
    persistence_store()
  end
end

defmodule AshJido.PersistenceAdapterTest.FixtureDomain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered?(true)
  end
end
