defmodule AshJido.TypeMapperTest do
  use ExUnit.Case, async: true

  alias AshJido.TypeMapper

  defmodule Status do
    use Ash.Type.Enum, values: [:open, :closed]
  end

  defmodule ShortName do
    use Ash.Type.NewType, subtype_of: :string, constraints: [min_length: 2, max_length: 8]
  end

  test "maps scalar, enum, newtype, array, and typed map constraints" do
    assert {:ok, 3} = Zoi.parse(TypeMapper.to_zoi!(:integer), 3)
    assert {:ok, :open} = Zoi.parse(TypeMapper.to_zoi!(Status), :open)
    assert {:ok, "open"} = Zoi.parse(TypeMapper.to_zoi!(Status), "open")
    assert {:error, _issues} = Zoi.parse(TypeMapper.to_zoi!(ShortName), "x")

    array = TypeMapper.to_zoi!({:array, :integer}, %{allow_nil?: false})
    assert {:ok, [1, 2]} = Zoi.parse(array, [1, 2])

    map =
      TypeMapper.to_zoi!(:map, %{
        allow_nil?: false,
        constraints: [fields: [name: [type: :string, allow_nil?: false]]]
      })

    assert {:ok, %{name: "Ada"}} = Zoi.parse(map, %{name: "Ada"})
  end

  test "unsupported custom types need an explicit schema" do
    assert_raise ArgumentError, ~r/schema override/, fn ->
      TypeMapper.to_zoi!(__MODULE__)
    end

    override = Zoi.string()
    assert {:ok, "value"} = TypeMapper.to_zoi!(__MODULE__, %{}, schema_override: override) |> Zoi.parse("value")
  end

  defmodule Address do
    use Ash.Resource, data_layer: :embedded

    attributes do
      attribute(:street, :string, allow_nil?: false, public?: true)
      attribute(:secret, :string, sensitive?: true, public?: true)
      attribute(:internal, :string)
    end
  end

  defp required(type, constraints \\ []) do
    TypeMapper.to_zoi!(type, %{allow_nil?: false, constraints: constraints})
  end

  test "temporal types accept native values or wire strings" do
    for {type, native} <- [
          {:datetime, DateTime.utc_now()},
          {:utc_datetime, ~U[2026-01-01 00:00:00Z]},
          {:utc_datetime_usec, ~U[2026-01-01 00:00:00.000001Z]},
          {:naive_datetime, ~N[2026-01-01 00:00:00]},
          {:time, ~T[10:00:00]}
        ] do
      schema = required(type)
      assert {:ok, ^native} = Zoi.parse(schema, native)
      assert {:ok, "2026-01-01"} = Zoi.parse(schema, "2026-01-01")
      assert {:error, _} = Zoi.parse(schema, 1)
      assert {:error, _} = Zoi.parse(schema, nil)
    end
  end

  test "binary is a string, term accepts anything, and atom accepts atoms or strings" do
    assert {:ok, <<1, 2>>} = Zoi.parse(required(:binary), <<1, 2>>)
    assert {:error, _} = Zoi.parse(required(:binary), 1)

    assert {:ok, {:any, [1]}} = Zoi.parse(required(:term), {:any, [1]})

    atom = required(:atom)
    assert {:ok, :x} = Zoi.parse(atom, :x)
    assert {:ok, "anything"} = Zoi.parse(atom, "anything")
    assert {:error, _} = Zoi.parse(atom, 1)
  end

  test "maps and structs without fields accept any map" do
    for schema <- [required(:map), required(:struct), required(:struct, instance_of: URI)] do
      assert {:ok, %{"a" => 1}} = Zoi.parse(schema, %{"a" => 1})
      assert {:error, _} = Zoi.parse(schema, a: 1)
    end
  end

  test "structs with fields project each field" do
    schema =
      required(:struct,
        fields: [
          name: [type: :string, allow_nil?: false],
          age: [type: :integer, constraints: [min: 0]]
        ]
      )

    assert {:ok, %{name: "Ada", age: 3}} = Zoi.parse(schema, %{name: "Ada", age: 3})
    assert {:ok, %{name: "Ada"}} = Zoi.parse(schema, %{name: "Ada"})
    assert {:error, [%{path: [:name]}]} = Zoi.parse(schema, %{age: 3})
    assert {:error, [%{path: [:age]}]} = Zoi.parse(schema, %{name: "Ada", age: -1})
  end

  test "embedded resource structs project public, non-sensitive attributes" do
    schema = required(:struct, instance_of: Address)

    assert {:ok, %{street: "Main"}} =
             Zoi.parse(schema, %{street: "Main", secret: "s", internal: "i"})

    assert {:error, [%{path: [:street]}]} = Zoi.parse(schema, %{secret: "s"})
  end

  test "unions accept any member type" do
    schema = required(:union, types: [int: [type: :integer], str: [type: :string, constraints: []]])
    assert {:ok, 1} = Zoi.parse(schema, 1)
    assert {:ok, "a"} = Zoi.parse(schema, "a")
    assert {:error, _} = Zoi.parse(schema, true)

    bounded = required(:union, types: [int: [type: :integer, constraints: [min: 5]], str: [type: :string]])
    assert {:ok, 5} = Zoi.parse(bounded, 5)
    assert {:error, _} = Zoi.parse(bounded, 4)

    assert_raise ArgumentError, ~r/Ash\.Type\.Union.*schema override/, fn -> required(:union) end

    override = Zoi.boolean()
    assert {:ok, true} = :union |> TypeMapper.to_zoi!(%{}, schema_override: override) |> Zoi.parse(true)
  end

  test "regex patterns apply and other pattern forms are rejected" do
    schema = required(:string, match: ~r/^a+$/)
    assert {:ok, "aa"} = Zoi.parse(schema, "aa")
    assert {:error, [%{code: :invalid_format}]} = Zoi.parse(schema, "ab")

    assert_raise ArgumentError, "unsupported Ash :match pattern", fn ->
      required(:string, match: "^a+$")
    end
  end

  test "keyword field configs set presence and description" do
    schema = TypeMapper.to_zoi!(:string, allow_nil?: false, description: "A name")
    assert schema.meta.description == "A name"
    assert {:ok, "x"} = Zoi.parse(schema, "x")
    assert {:error, _} = Zoi.parse(schema, nil)

    assert {:ok, nil} = Zoi.parse(TypeMapper.to_zoi!(:string, allow_nil?: true), nil)
  end

  test "uuid validation rejects non-binary values" do
    assert :ok = TypeMapper.validate_uuid("5f07e604-3f19-4143-b835-00cb0490d620", [])
    assert {:error, "must be a UUID"} = TypeMapper.validate_uuid(123, [])
    assert {:error, "must be a UUID"} = TypeMapper.validate_uuid(nil, [])
  end
end
