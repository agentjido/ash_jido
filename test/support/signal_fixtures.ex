# Fixtures for AshJido.V3SignalTest. They live in test/support so Mix compiles
# them once instead of on every test run.
defmodule AshJido.V3SignalTest.ImplicitNotifierResource do
  @moduledoc false
  use Ash.Resource,
    domain: AshJido.V3SignalTest.ImplicitNotifierDomain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshJido]

  attributes do
    uuid_primary_key(:id)
    attribute(:name, :string, allow_nil?: false, public?: true)
  end

  actions do
    defaults([:read, create: [:name]])
  end

  jido do
    signal_bus(:ash_jido_test_bus)
    publish(:create, "test.implicit.created", include: [:id, :name])
  end
end

defmodule AshJido.V3SignalTest.ImplicitNotifierDomain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(AshJido.V3SignalTest.ImplicitNotifierResource)
  end
end
