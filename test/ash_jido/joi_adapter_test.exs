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

  defmodule WithPattern do
    use Ash.TypedStruct

    typed_struct do
      field(:name, :string, allow_nil?: false, constraints: [match: ~r/^a+$/i])
    end
  end

  test "patterns work as strings, regexes and array item constraints" do
    for pattern <- ["^a+$", ~r/^a+$/, {"^a+$", "i"}] do
      schema = Joi.from!(AshJido.Type, :string, match: pattern)
      assert {:ok, "aa"} = Joi.parse(schema, "aa")
      assert {:error, _} = Joi.parse(schema, "ab")
    end

    items = Joi.from!(AshJido.Type, {:array, :string}, items: [match: "^a+$"])
    assert {:ok, ["aa"]} = Joi.parse(items, ["aa"])
    assert {:error, [%{path: [1]}]} = Joi.parse(items, ["aa", "b"])
    assert {:error, _} = Joi.from(AshJido.Type, :string, match: "[")
    assert {:error, _} = Joi.from(AshJido.Type, :string, match: nil)
  end

  test "preserves flags from the pattern cached by Ash in a typed struct" do
    schema = Joi.from!(AshJido.TypedStruct, WithPattern)
    assert {:ok, %{name: "AA"}} = Joi.parse(schema, %{name: "AA"})
    assert {:error, [%{path: [:name]}]} = Joi.parse(schema, %{name: "AB"})
  end

  defmodule WithUnsupportedField do
    use Ash.TypedStruct

    typed_struct do
      field(:email, :ci_string, allow_nil?: false)
    end
  end

  test "typed structs report unsupported fields and reject options" do
    assert {:error, message} = Joi.from(AshJido.TypedStruct, WithUnsupportedField)
    assert message =~ "does not support Ash type Ash.Type.CiString"

    assert {:error, "expected an Ash.TypedStruct module without options"} =
             Joi.from(AshJido.TypedStruct, AshJido.Test.SampleExtractionResult, strict: true)

    assert {:error, "expected an Ash.TypedStruct module without options"} =
             AshJido.TypedStruct.schema("not a module", [])
  end

  test "atom choices must be a nonempty list of atoms" do
    for invalid <- [[], "x", [:x, "y"], [1, 2], nil] do
      assert {:error, _} = Joi.from(AshJido.Type, :atom, one_of: invalid)
      assert {:error, _} = Joi.from(AshJido.Type, {:array, :atom}, items: [one_of: invalid])
    end

    schema = Joi.from!(AshJido.Type, :atom, one_of: [:x, :y])
    assert {:ok, :x} = Joi.parse(schema, :x)
    assert {:ok, "y"} = Joi.parse(schema, "y")
    assert {:error, _} = Joi.parse(schema, :z)
  end

  test "uses the float bounds normalized by Ash, including in array items" do
    opts = [min: "1.5", max: "2.5"]
    schema = Joi.from!(AshJido.Type, :float, opts)
    list = Joi.from!(AshJido.Type, {:array, :float}, items: opts)
    assert {:ok, normalized} = Ash.Type.validate_constraints(Ash.Type.Float, opts)

    for value <- [1.0, 1.5, 2.0, 2.5, 3.0] do
      case cast(:float, value, normalized) do
        {:ok, expected} ->
          assert Joi.parse(schema, value) === {:ok, expected}
          assert Joi.parse(list, [value]) === {:ok, [expected]}

        {:error, _} ->
          assert {:error, _} = Joi.parse(schema, value)
          assert {:error, _} = Joi.parse(list, [value])
      end
    end

    assert {:error, _} = Joi.parse(schema, 2)
    assert {:ok, 2.0} = cast(:float, 2, normalized)
    assert {:ok, 2.0} = Joi.parse(schema, 2, coerce: true)
    assert {:error, _} = Joi.from(AshJido.Type, :float, min: nil)
  end

  test "unknown array types and ambiguous bounds return errors" do
    assert {:error, _} = Joi.from(AshJido.Type, {:array, :unknown}, min_length: 1)
    assert {:error, _} = Joi.from(AshJido.Type, :integer, min: 1, min: 3)
    assert {:error, _} = Joi.from(AshJido.Type, {:array, :integer}, items: [min: 1, min: 3])
  end

  defp cast(type, value, opts) do
    with {:ok, constraints} <- Ash.Type.init(type, opts),
         {:ok, cast} <- Ash.Type.cast_input(type, value, constraints) do
      Ash.Type.apply_constraints(type, cast, constraints)
    end
  end
end
