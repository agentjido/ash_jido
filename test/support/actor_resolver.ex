defmodule AshJido.Test.Actor do
  @moduledoc false
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute(:id, :string, primary_key?: true, allow_nil?: false)
    attribute(:credential, :string, sensitive?: true)
  end
end

defmodule AshJido.Test.ActorResolver do
  @moduledoc false
  @behaviour AshJido.ActorScope

  alias AshJido.Test.Actor

  @impl true
  def reference(%Actor{id: "blank"}, _context), do: {:ok, %{type: "user", id: ""}}
  def reference(%Actor{id: id}, _context), do: {:ok, %{type: "user", id: id}}
  def reference(_actor, _context), do: {:error, :unknown_actor}

  @impl true
  def resolve_actor(%{type: "user", id: "missing"}, _context), do: {:error, :not_found}
  def resolve_actor(%{type: "user", id: id}, _context), do: {:ok, %Actor{id: id}}
end
