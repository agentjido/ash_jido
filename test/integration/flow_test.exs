defmodule AshJido.V3FlowTest do
  use ExUnit.Case, async: true

  alias AshJido.V3FlowTest.{CreateAndFetchFlow, ParallelCalculationsFlow}

  test "generated Actions compose in a sequential Jido Flow" do
    email = "flow-#{System.unique_integer([:positive])}@example.com"

    assert {:ok, %{result: %{email: ^email}}} =
             Jido.Exec.run(CreateAndFetchFlow, %{name: "Flow User", email: email}, %{})
  end

  test "independent generated Actions compose in a parallel Jido Flow" do
    assert {:ok, %{left: 6, right: 10}} =
             Jido.Exec.run(ParallelCalculationsFlow, %{left: 3, right: 5}, %{}, max_concurrency: 2)
  end

  test "AshJido does not add a second Flow runtime" do
    refute Code.ensure_loaded?(AshJido.Flow)
  end
end
