defmodule AshJido.InfoTest do
  use ExUnit.Case, async: true

  alias AshJido.Info
  alias AshJido.Test.{ReactiveResource, User}

  defmodule PlainResource do
    @moduledoc false
    use Ash.Resource, data_layer: :embedded

    attributes do
      attribute(:id, :string, primary_key?: true, allow_nil?: false)
    end
  end

  test "jido_signal_bus/1 returns the configured bus and the deprecated signal_bus/1 agrees" do
    assert {:ok, :ash_jido_test_bus} = Info.jido_signal_bus(ReactiveResource)
    assert :error = Info.jido_signal_bus(User)

    {deprecated, :error} = {apply(Info, :signal_bus, [ReactiveResource]), apply(Info, :signal_bus, [User])}
    assert deprecated == {:ok, :ash_jido_test_bus}

    assert {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(Info)
    assert Enum.any?(docs, &match?({{:function, :signal_bus, 1}, _, _, _, %{deprecated: _}}, &1))
  end

  test "publications/1 distinguishes a resource without publications from a non-AshJido module" do
    assert {:ok, [_ | _]} = Info.publications(ReactiveResource)
    assert {:ok, []} = Info.publications(User)
    assert :error = Info.publications(PlainResource)
    assert :error = Info.publications(AshJido.Test.Domain)
  end
end
