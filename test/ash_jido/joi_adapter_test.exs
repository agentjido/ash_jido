Code.require_file("test/support/joi_adapter_case.exs", Mix.Project.deps_paths()[:jido])

defmodule AshJido.JoiAdapterTest do
  use ExUnit.Case, async: true
  alias Jido.Joi

  test "projects Ash fields into ordinary Joi objects" do
    schema = Joi.object(%{age: Joi.from!(AshJido.Type, :integer, min: 1)})
    assert {:ok, %{age: 2}} = Joi.parse(schema, %{age: 2})
    assert {:error, _} = Joi.parse(schema, %{age: 0})
    assert {:error, _} = Joi.parse(schema, %{})
  end

  defmodule Status do
    use Ash.Type.Enum, values: [:open, :closed]
  end

  defmodule ShortName do
    use Ash.Type.NewType, subtype_of: :string, constraints: [min_length: 2, max_length: 8]
  end

  test "the shared native Joi scalar contract holds" do
    Joi.object(
      %{
        name: Joi.from!(AshJido.Type, :string),
        active: Joi.from!(AshJido.Type, :boolean),
        count: Joi.from!(AshJido.Type, Ash.Type.Integer)
      },
      unrecognized_keys: :error
    )
    |> Joi.AdapterCase.check_scalars!()
  end

  test "the projection and Ash agree on typed values and numeric bounds" do
    for {type, constraints, values} <- [
          {:integer, [min: 1, max: 3], [0, 1, 2, 3, 4]},
          {:boolean, [], [true, false]},
          {ShortName, [], ["a", "ab", "abcdefgh", "abcdefghi"]},
          {:uuid, [], ["bad", "5f07e604-3f19-4143-b835-00cb0490d620"]},
          {{:array, :integer}, [items: [min: 1]], [[1, 2], [], [0]]}
        ] do
      schema = Joi.from!(AshJido.Type, type, constraints)

      for value <- values do
        case cast(type, value, constraints) do
          {:ok, expected} -> assert Joi.parse(schema, value) === {:ok, expected}
          _ -> assert {:error, _} = Joi.parse(schema, value)
        end
      end
    end
  end

  test "the projected input keeps wire values until Ash casts them" do
    for {input, expected} <- [{" Ada ", "Ada"}, {"  ", nil}] do
      assert {:ok, ^input} = Joi.parse(Joi.from!(AshJido.Type, :string), input)
      assert {:ok, ^expected} = cast(:string, input, [])
    end

    assert {:ok, :open} = cast(Status, "open", [])
    assert {:ok, "open"} = Joi.parse(Joi.from!(AshJido.Type, Status), "open")
    assert {:error, _} = Joi.parse(Joi.from!(AshJido.Type, Status), "other")
  end

  test "typed structs project required fields and collection constraints" do
    schema = Joi.from!(AshJido.TypedStruct, AshJido.Test.SampleExtractionResult)
    input = %{name: "Ada", category: :a, roles: [:admin]}
    assert {:ok, ^input} = Joi.parse(schema, input)
    assert {:error, _} = Joi.parse(schema, Map.delete(input, :name))
    assert {:error, _} = Joi.parse(schema, %{input | roles: [:other]})
  end

  test "invalid inputs and unsupported constraints require an explicit decision" do
    assert {:error, _} = Joi.from(AshJido.TypedStruct, Status)
    assert {:error, _} = Joi.from(AshJido.Type, __MODULE__)
    assert {:error, _} = Joi.from(AshJido.Type, :integer, min: "invalid")
    assert {:error, _} = Joi.from(AshJido.Type, :string, trim?: true)
    assert {:error, _} = Joi.from(AshJido.Type, {:array, :integer}, items: [minn: 3])
  end

  defp cast(type, value, opts) do
    with {:ok, constraints} <- Ash.Type.init(type, opts),
         {:ok, cast} <- Ash.Type.cast_input(type, value, constraints) do
      Ash.Type.apply_constraints(type, cast, constraints)
    end
  end
end
