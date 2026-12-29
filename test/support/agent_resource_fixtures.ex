# Fixtures for AshJido.AgentResourceTest. They live in test/support so Mix compiles
# them once instead of on every test run.
defmodule AshJido.AgentResourceTest.Wait do
  @moduledoc false
  use Jido.Flow, name: "ash_agent_resource_wait"

  flow do
    await("finish", event: "finish")
    output(result("finish"))
  end
end

defmodule AshJido.AgentResourceTest.Counter do
  @moduledoc false
  use Jido.Agent, name: "ash_agent_resource_counter"

  alias Jido.Joi

  state do
    schema Joi.object(%{count: Joi.default(Joi.integer(), 0), hidden: Joi.default(Joi.string(), "private")})
  end

  routes do
    signal_source("/test/ash-agent-resource")

    route "counter.set", as: :set_count do
      action %{count: count},
        context: context,
        schema: Joi.object(%{count: Joi.integer()}),
        output_schema: Joi.object(%{state: Joi.object(%{count: Joi.integer(), hidden: Joi.string()})}) do
        {:ok, %{state: %{context.agent_state | count: count}}}
      end

      state(from: output(:state))
    end

    route "counter.wait", AshJido.AgentResourceTest.Wait, as: :wait do
      state(:unchanged)
    end

    route "counter.private", as: :private_route do
      action _params do
        {:ok, %{}}
      end

      state(:unchanged)
    end

    route "counter.literal", as: :literal do
      action _params, schema: Joi.object(%{value: Joi.literal("exact")}) do
        {:ok, %{}}
      end

      state(:unchanged)
    end

    route "counter.nested", as: :nested do
      action _params,
        schema:
          Joi.object(%{
            items: Joi.list(Joi.object(%{name: Joi.string(), kind: Joi.enum([:open, :closed])}))
          }) do
        {:ok, %{}}
      end

      state(:unchanged)
    end

    route "other.*" do
      action _params do
        {:ok, %{}}
      end

      state(:unchanged)
    end

    route "other.overlap", as: :overlap do
      action _params, schema: Joi.object(%{}) do
        {:ok, %{}}
      end

      state(:unchanged)
    end
  end
end

defmodule AshJido.AgentResourceTest.Other do
  @moduledoc false
  use Jido.Agent, name: "ash_agent_resource_other"
end

defmodule AshJido.AgentResourceTest.Resource do
  @moduledoc false
  use Ash.Resource,
    domain: AshJido.AgentResourceTest.Domain,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshJido.Agent]

  jido_agent do
    agent(AshJido.AgentResourceTest.Counter)
    instance(AshJido.AgentResourceTest.Instance)
    expose_lifecycle([:start, :activate, :inspect, :status, :stop])
    expose_routes([:set_count, :wait, :nested])
    expose_state([:count])
    route_arguments(wait: [])
  end

  policies do
    policy always() do
      authorize_if(actor_present())
    end
  end
end

defmodule AshJido.AgentResourceTest.Domain do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource(AshJido.AgentResourceTest.Resource)
  end
end
