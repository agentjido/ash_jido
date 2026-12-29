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
  use ExUnit.Case, async: true
  alias HexConsumer.Note

  test "the generated Action checks access again after revocation" do
    grants = start_supervised!({Agent, fn -> MapSet.new(["writer"]) end})
    context = %{ash: %{actor: %{id: "writer", grants: grants}}}
    # The ETS table outlives a test, so compare against the notes stored before this run.
    existing = notes()

    assert {:ok, %{result: %{id: id}}} = Jido.Exec.run(Note.Jido.Create, %{title: "First"}, context)
    before_revocation = notes()
    assert [%Note{id: ^id, title: "First"}] = Map.values(Map.drop(before_revocation, Map.keys(existing)))

    Agent.update(grants, &MapSet.delete(&1, "writer"))

    assert {:error, %Jido.Error.ExecutionError{details: %{reason: :forbidden}}} =
             Jido.Exec.run(Note.Jido.Create, %{title: "Second"}, context)

    assert notes() == before_revocation
  end

  defp notes, do: Map.new(Ash.read!(Note), &{&1.id, &1})
end
