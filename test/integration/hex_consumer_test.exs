defmodule HexConsumer.CanWrite do
  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the actor has write access"

  @impl true
  def match?(%{id: id, grants: grants}, _, _), do: Agent.get(grants, &MapSet.member?(&1, id))
  def match?(_, _, _), do: false
end

defmodule HexConsumer.Note do
  use Ash.Resource,
    domain: HexConsumer.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshJido],
    authorizers: [Ash.Policy.Authorizer]

  ets do
    private?(true)
  end

  attributes do
    uuid_primary_key(:id)
    attribute(:title, :string, public?: true, allow_nil?: false)
  end

  actions do
    defaults([:read, create: [:title]])
  end

  policies do
    policy action_type(:create) do
      authorize_if(HexConsumer.CanWrite)
    end

    policy action_type(:read) do
      authorize_if(always())
    end
  end

  jido do
    action(:create, name: "create_note")
  end
end

defmodule HexConsumer.Domain do
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(HexConsumer.Note)
  end
end

defmodule HexConsumerTest do
  use ExUnit.Case
  alias HexConsumer.Note

  test "the generated Action checks access again after revocation" do
    grants = start_supervised!({Agent, fn -> MapSet.new(["writer"]) end})
    context = %{ash: %{actor: %{id: "writer", grants: grants}}}

    assert {:ok, %{result: %{id: id}}} = Jido.Exec.run(Note.Jido.Create, %{title: "First"}, context)
    assert [%Note{id: ^id, title: "First"}] = before_revocation = Ash.read!(Note)

    Agent.update(grants, &MapSet.delete(&1, "writer"))

    assert {:error, %Jido.Error.ExecutionError{details: %{reason: :forbidden}}} =
             Jido.Exec.run(Note.Jido.Create, %{title: "Second"}, context)

    assert Ash.read!(Note) == before_revocation
  end
end
