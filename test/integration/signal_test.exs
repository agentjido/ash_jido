defmodule AshJido.V3SignalTest do
  use ExUnit.Case, async: true

  defmodule ImplicitNotifierResource do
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

  defmodule ImplicitNotifierDomain do
    @moduledoc false
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource(AshJido.V3SignalTest.ImplicitNotifierResource)
    end
  end

  setup do
    start_supervised!({Jido.Signal.Bus, name: :ash_jido_test_bus})

    assert {:ok, _subscription} =
             Jido.Signal.Bus.subscribe(:ash_jido_test_bus, "**", target: self())

    :ok
  end

  test "one generated Action produces one notifier signal with safe data" do
    assert {:ok, %{result: result}} =
             Jido.Exec.run(
               AshJido.Test.ReactiveResource.Jido.Create,
               %{name: "Signal"},
               %{ash: %{actor: %{id: "actor-1"}}}
             )

    assert result.name == "Signal"

    assert_receive {:signal, %Jido.Signal{type: "test.resource.created"} = signal}, 1_000
    assert signal.data.name == "Signal"
    refute Map.has_key?(signal.data, :secret)
    assert get_in(signal.data, [:ash_jido, :actor_id]) == "actor-1"
    assert_no_other_signals()
  end

  test "publications emit without listing AshJido.Notifier, and the notifier is attached once" do
    assert Ash.Resource.Info.notifiers(ImplicitNotifierResource) == [AshJido.Notifier]
    assert Enum.count(Ash.Resource.Info.notifiers(AshJido.Test.ReactiveResource), &(&1 == AshJido.Notifier)) == 1

    ImplicitNotifierResource
    |> Ash.Changeset.for_create(:create, %{name: "Implicit"})
    |> Ash.create!()

    assert_receive {:signal, %Jido.Signal{type: "test.implicit.created", data: %{name: "Implicit"}}}, 1_000
    assert_no_other_signals()
  end

  test "changes-only publications remove private fields" do
    record =
      AshJido.Test.ReactiveResource
      |> Ash.Changeset.for_create(:create, %{name: "Private signal"})
      |> Ash.create!()

    assert_receive {:signal, %Jido.Signal{type: "test.resource.created"}}, 1_000

    record
    |> Ash.Changeset.for_update(:internal_update, %{secret: "hidden"})
    |> Ash.update!()

    assert_receive {:signal, %Jido.Signal{type: "test.resource.internal_updated", data: %{}}},
                   1_000
  end

  # The bus sends each published signal before it replies, so a marker published
  # now arrives after every signal the action produced.
  defp assert_no_other_signals do
    {:ok, marker} = Jido.Signal.new("test.marker", %{}, source: "/test")
    assert {:ok, _recorded} = Jido.Signal.Bus.publish(:ash_jido_test_bus, [marker])
    assert_receive {:signal, %Jido.Signal{} = next}, 1_000
    assert next.type == "test.marker"
  end
end
