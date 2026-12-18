defmodule AshJido.Type do
  @moduledoc """
  Projects Ash input types into native Joi schemas through the V3 type mapper.

      Jido.Joi.from!(AshJido.Type, :integer, min: 1, max: 100)

  A field is required unless wrapped in a Joi presence modifier. Constraints
  apply to the projected input. Ash still owns casting, custom validations,
  resource defaults and authorization. Use Ash to obtain the final Ash value.
  """
  @behaviour Jido.Joi.Adapter

  @impl true
  def schema(type, opts) do
    with :ok <- check_options(type, opts),
         {:ok, _validated} <- validate_options(type, opts) do
      {:ok, AshJido.TypeMapper.to_zoi!(type, %{allow_nil?: false, constraints: opts})}
    end
  rescue
    error in [ArgumentError, Protocol.UndefinedError] -> {:error, Exception.message(error)}
  end

  # Check constraint values without importing defaults from the Ash casting pipeline.
  defp validate_options(_, []), do: {:ok, []}
  defp validate_options(type, opts), do: Ash.Type.validate_constraints(Ash.Type.get_type(type), opts)

  defp check_options({:array, type}, opts) do
    with :ok <- allowed(opts, [:min_length, :max_length, :items]) do
      check_options(type, Keyword.get(opts, :items, []))
    end
  end

  defp check_options(type, opts) when is_atom(type) do
    keys =
      case Ash.Type.get_type(type) do
        Ash.Type.String -> [:min_length, :max_length, :match]
        Ash.Type.Integer -> [:min, :max]
        Ash.Type.Float -> [:min, :max]
        Ash.Type.Atom -> [:one_of]
        _ -> []
      end

    allowed(opts, keys)
  end

  defp check_options(_, _), do: {:error, "expected an Ash type"}

  defp allowed(opts, keys) do
    if Keyword.keyword?(opts) and Keyword.drop(opts, keys) == [] do
      :ok
    else
      {:error, "unsupported Ash projection options, expected keys from #{inspect(keys)}"}
    end
  end
end
