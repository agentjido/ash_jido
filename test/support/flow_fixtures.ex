# Fixtures for AshJido.V3FlowTest. They live in test/support so Mix compiles
# them once instead of on every test run.
defmodule AshJido.V3FlowTest.CreateAndFetchFlow do
  @moduledoc false
  use Jido.Flow, name: "ash_jido_create_and_fetch"

  flow do
    step "create",
      action: AshJido.Test.Domain.Jido.RegisterUser,
      params: %{
        name: input(:name),
        email: input(:email)
      }

    step "fetch",
      action: AshJido.Test.Domain.Jido.GetUser,
      params: %{
        id: result("create", [:result, :id])
      }

    output result("fetch")
  end
end

defmodule AshJido.V3FlowTest.ParallelCalculationsFlow do
  @moduledoc false
  use Jido.Flow, name: "ash_jido_parallel_calculations"

  flow do
    step "left",
      action: AshJido.Test.Domain.Jido.DoubleValue,
      params: %{value: input(:left)}

    step "right",
      action: AshJido.Test.Domain.Jido.DoubleValue,
      params: %{value: input(:right)}

    output %{
      left: result("left", :result),
      right: result("right", :result)
    }
  end
end
