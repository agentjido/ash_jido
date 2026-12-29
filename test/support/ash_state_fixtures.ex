# Fixtures for AshJido.AshStateTest. They live in test/support so Mix compiles
# them once instead of on every test run.
defmodule AshJido.AshStateTest.Repo do
  @moduledoc false
  use AshSqlite.Repo, otp_app: :ash_jido

  def min_sqlite_version, do: %Version{major: 3, minor: 38, patch: 0}
  def write_transactions?, do: true

  def split_repo(_, :read), do: AshJido.AshStateTest.OtherRepo
  def split_repo(_, _), do: __MODULE__
end

defmodule AshJido.AshStateTest.Row do
  @moduledoc false
  use Ash.Resource, domain: AshJido.AshStateTest.Domain, data_layer: AshSqlite.DataLayer

  sqlite do
    table "counters"
    repo(AshJido.AshStateTest.Repo)
  end

  attributes do
    uuid_primary_key(:id)
    attribute(:count, :integer, allow_nil?: false, constraints: [min: 0])
    attribute(:lock_version, :integer, allow_nil?: false, default: 1)
  end

  actions do
    defaults([:read, create: [:count]])

    update :set_count do
      primary?(true)
      accept([:count])
      require_atomic?(false)
      change(optimistic_lock(:lock_version))
    end
  end
end

defmodule AshJido.AshStateTest.UnlockedRow do
  @moduledoc false
  use Ash.Resource, data_layer: :embedded

  attributes do
    uuid_primary_key(:id)
    attribute(:lock_version, :integer, allow_nil?: false, default: 1)
  end

  actions do
    defaults([:update])
  end
end

defmodule AshJido.AshStateTest.Checkpoint do
  @moduledoc false
  use Ash.Resource, domain: AshJido.AshStateTest.Domain, data_layer: AshSqlite.DataLayer, extensions: [AshJido]

  sqlite do
    table "checkpoints"
    repo(AshJido.AshStateTest.Repo)
  end

  jido do
    persistence_store()
  end
end

defmodule AshJido.AshStateTest.SplitRead do
  @moduledoc false
  use Ash.Resource, domain: AshJido.AshStateTest.Domain, data_layer: AshSqlite.DataLayer

  sqlite do
    table "split_reads"
    repo(&AshJido.AshStateTest.Repo.split_repo/2)
  end

  attributes do
    uuid_primary_key(:id)
  end
end

defmodule AshJido.AshStateTest.Domain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(AshJido.AshStateTest.Checkpoint)
    resource(AshJido.AshStateTest.Row)
    resource(AshJido.AshStateTest.SplitRead)
  end
end

defmodule AshJido.AshStateTest.AdmissionBarrier do
  @moduledoc false
  use Jido.Plugin

  @impl true
  def admit(_runtime, %{caller_context: %{writer: writer}}, _opts) do
    send(writer, {:row_loaded, self()})

    receive do
      :write_finished -> {:ok, nil}
    end
  end

  def admit(_runtime, _admission, _opts), do: {:ok, nil}
end

defmodule AshJido.AshStateTest.Add do
  @moduledoc false
  use Jido.Action, name: "ash_state_add", schema: Jido.Joi.object(%{by: Jido.Joi.integer()})

  alias AshJido.State

  @impl true
  def run(%{by: by}, context) do
    row = context.plugin_inputs[State].runtime.row
    proposal = %{count: row.count + by}
    {:ok, proposal, [State.update(proposal)]}
  end
end
