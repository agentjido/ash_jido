defmodule AshJido.TypedStruct do
  @moduledoc """
  Imports the fields of an Ash.TypedStruct as a Joi object for Action input.
  The resulting schema parses maps. It does not construct an Ash struct.
  """
  @behaviour Jido.Joi.Adapter

  @impl true
  def schema(module, []) when is_atom(module) do
    if match?({:module, _}, Code.ensure_compiled(module)) and
         Ash.Type.NewType.new_type?(module) and
         Ash.Type.get_type(Ash.Type.NewType.subtype_of(module)) == Ash.Type.Struct and
         Keyword.has_key?(module.subtype_constraints(), :fields) do
      {:ok, AshJido.TypeMapper.typed_struct_to_schema(module)}
    else
      {:error, "expected an Ash.TypedStruct module"}
    end
  rescue
    error in ArgumentError -> {:error, Exception.message(error)}
  end

  def schema(_, _), do: {:error, "expected an Ash.TypedStruct module without options"}
end
