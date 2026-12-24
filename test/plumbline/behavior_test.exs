# Plumbline requires Elixir 1.20. Older test lanes run these requirements as plain tests.
unless Version.match?(System.version(), "~> 1.20") do
  defmodule Plumbline.BehaviorCase do
    @moduledoc false
    defmacro __using__(opts) do
      quote do
        use ExUnit.Case, unquote(opts)
        import Plumbline.BehaviorCase, only: [requirement: 2]
      end
    end

    defmacro requirement(name, do: body) do
      quote do
        test unquote("requirement " <> name), do: unquote(body)
      end
    end
  end
end

defmodule AshJido.BehaviorTest do
  use Plumbline.BehaviorCase, async: false

  alias AshJido.Test.Domain.Jido.GetUser
  alias AshJido.Test.ProtectedResource
  alias AshJido.Test.ProtectedResource.Jido.Create

  requirement "generated Actions omit sensitive fields" do
    user =
      Ash.Seed.seed!(AshJido.Test.User, %{
        name: "Ada",
        email: "sensitive-#{System.unique_integer([:positive])}@example.com",
        secret: "do-not-return"
      })

    assert {:ok, %{result: result}} = Jido.Exec.run(GetUser, %{id: user.id}, %{})
    assert result.id == user.id
    refute Map.has_key?(result, :secret)
    refute inspect(result) =~ "do-not-return"
  end

  requirement "callers cannot disable Ash authorization" do
    title = "Unauthorized #{System.unique_integer([:positive])}"
    params = %{title: title, owner_id: "owner-1"}

    assert {:error, %Jido.Error.InternalError{details: %{reason: :internal}}} =
             Jido.Exec.run(Create, params, %{ash: %{authorize?: false}})

    refute Enum.any?(Ash.read!(ProtectedResource), &(&1.title == title))
  end
end
