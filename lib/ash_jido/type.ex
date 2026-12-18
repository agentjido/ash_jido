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
    type = Ash.Type.get_type(type)

    with true <- Ash.Type.ash_type?(type),
         :ok <- check_options(type, opts),
         {:ok, validated} <- validate_options(type, opts) do
      constraints = projection(validated, opts)
      {:ok, AshJido.TypeMapper.to_zoi!(type, %{allow_nil?: false, constraints: constraints})}
    else
      false -> {:error, "expected an Ash type"}
      {:error, _} = error -> error
    end
  rescue
    error in [ArgumentError, Protocol.UndefinedError] -> {:error, Exception.message(error)}
  end

  defp validate_options(_, []), do: {:ok, []}
  defp validate_options(type, opts), do: Ash.Type.validate_constraints(type, opts)

  # Keep normalized values, including array item bounds, without adding Ash casting defaults.
  defp projection(validated, opts) do
    Enum.map(opts, fn
      {:items, items} -> {:items, projection(Keyword.fetch!(validated, :items), items)}
      {key, _} -> {key, Keyword.fetch!(validated, key)}
    end)
  end

  defp check_options({:array, type}, opts) do
    with :ok <- allowed(opts, [:min_length, :max_length, :items]) do
      check_options(type, Keyword.get(opts, :items, []))
    end
  end

  defp check_options(type, opts) do
    keys =
      case type do
        Ash.Type.String -> [:min_length, :max_length, :match]
        Ash.Type.Integer -> [:min, :max]
        Ash.Type.Float -> [:min, :max]
        Ash.Type.Atom -> [:one_of]
        _ -> []
      end

    allowed(opts, keys)
  end

  defp allowed(opts, keys) do
    cond do
      not Keyword.keyword?(opts) or Keyword.drop(opts, keys) != [] ->
        {:error, "unsupported Ash projection options, expected keys from #{inspect(keys)}"}

      Keyword.new(opts) != opts or Enum.any?(opts, &is_nil(elem(&1, 1))) ->
        {:error, "Ash constraints must have unique keys and non-nil values"}

      true ->
        :ok
    end
  end
end
