defmodule AshJidoConsumer.DurableStateTest do
  use ExUnit.Case, async: false

  alias AshJido.Persistence.Adapter
  alias AshJido.State
  alias AshJidoConsumer.Infrastructure.{Counter, JidoStore}
  alias Ecto.Adapters.SQL.Sandbox
  alias Jido.AgentServer

  defmodule CounterAgent do
    use Jido.Agent, name: "durable_counter"
    import AshJido.State, only: [ash: 1]

    state do
      ash(Counter)
    end

    routes do
      signal_source "/test/counter"

      route "counter.request", as: :request do
        flow do
          await "approval", event: "counter.approved"

          step "add", [_approval <- result("approval"), context <- context()] do
            count = context.plugin_inputs[State].runtime.row.count
            {:ok, %{}, [State.update(%{count: count + 1})]}
          end

          output result("add")
        end

        state(:unchanged)
      end

      route "counter.add", as: :add do
        action _params, context: context do
          count = context.plugin_inputs[State].runtime.row.count
          {:ok, %{}, [State.update(%{count: count + 1})]}
        end

        state(:unchanged)
      end
    end
  end

  defmodule Machine do
    use Jido.Agent, name: "bound_counter", plugins: [Jido.Plugin.FSM]
    import AshJido.State, only: [ash: 2]

    state do
      ash(Counter, fsm: :state)
    end

    state_machine do
      initial :open
      transition(:close, from: :open, route: :close, to: :closed)
      transition(:reopen, from: :closed, route: :reopen, to: :open)
      transition(:overwrite, from: :open, route: :overwrite, to: :closed)
    end

    routes do
      signal_source "/test/counter"

      route "counter.close", as: :close do
        action _params do
          {:ok, %{}, [State.update(%{count: 1})]}
        end

        state(:unchanged)
      end

      route "counter.reopen", as: :reopen do
        action _params do
          {:ok, %{}}
        end

        state(:unchanged)
      end

      route "counter.overwrite", as: :overwrite do
        action _params do
          {:ok, %{}, [State.update(%{state: :open})]}
        end

        state(:unchanged)
      end
    end
  end

  @instance __MODULE__.JidoInstance
  @opts [resource: JidoStore]

  setup do
    owner = Sandbox.start_owner!(AshJidoConsumer.Repo, shared: true)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    start_runtime()
    %{row: Ash.create!(Counter, %{id: Jido.Id.uuid7()})}
  end

  defp start_runtime do
    start_supervised!(
      {Jido, name: @instance, namespace: "ash-jido/state", persistence: {Adapter, @opts}},
      id: @instance
    )
  end

  test "an update survives restore without the proposal in the checkpoint", %{row: row} do
    server = start_agent(CounterAgent, row.id)
    assert {:ok, %{status: :committed}} = AgentServer.call(server, CounterAgent.add_signal!())
    assert :ok = Jido.stop_agent(@instance, row.id)

    assert {:ok, %{state: %{ash_changes: nil}}, _, 1, turn} =
             Jido.Persistence.load_agent_with_server_turn(@instance, CounterAgent, row.id, [])

    refute Map.has_key?(turn, :plugin_inputs)
    server = start_agent(CounterAgent, row.id, :restore)
    assert {:ok, %{status: :committed}} = AgentServer.call(server, CounterAgent.add_signal!())
    assert %{count: 2, lock_version: 3} = Ash.get!(Counter, row.id)
  end

  test "a waiting Turn saves the version and reads the authorized row again on restore", %{
    row: row
  } do
    server = start_agent(CounterAgent, row.id)

    assert {:ok, %{status: :waiting, turn_id: id, waits: [wait]}} =
             AgentServer.call(server, CounterAgent.request_signal!())

    assert {:ok, _, _, 0, turn} =
             Jido.Persistence.load_agent_with_server_turn(@instance, CounterAgent, row.id, [])

    assert %{runtime: nil, revalidate: 1} = turn.plugin_inputs[State]
    assert :ok = stop_supervised(@instance)
    start_runtime()
    server = start_agent(CounterAgent, row.id, :restore)
    signal = Jido.Signal.new!("counter.approved", %{}, source: "/test/counter")

    assert {:ok, %{status: :committed}} =
             AgentServer.call(server, signal, resume_wait: {id, wait.id})

    assert %{count: 1, lock_version: 2} = Ash.get!(Counter, row.id)
  end

  test "a changed row fails recovery without running the waiting action", %{row: row} do
    server = start_agent(CounterAgent, row.id)
    assert {:ok, %{status: :waiting}} = AgentServer.call(server, CounterAgent.request_signal!())
    assert :ok = stop_supervised(@instance)
    Ash.update!(row, %{count: 10})
    start_runtime()
    server = start_agent(CounterAgent, row.id, :restore)
    assert {:ok, %{status: :committed}} = AgentServer.call(server, CounterAgent.add_signal!())
    assert %{count: 11, lock_version: 3} = Ash.get!(Counter, row.id)
  end

  test "a binding must select a writable, required atom that covers every state" do
    for field <- [:id, :count, :lock_version, :missing] do
      assert {:error, :invalid_ash_fsm_binding} =
               State.verify(%{resource: Counter, fsm: field}, Machine.definition())
    end

    definition = Machine.definition()

    plugins =
      Enum.map(definition.plugins, fn
        %{provider: Jido.Plugin.FSM} = entry -> put_in(entry.data.initial, :unknown)
        entry -> entry
      end)

    assert {:error, :invalid_ash_fsm_binding} =
             State.verify(%{resource: Counter, fsm: :state}, %{definition | plugins: plugins})
  end

  test "the FSM and proposed fields commit together and respect authorization", %{row: row} do
    server = start_agent(Machine, row.id)

    assert {:ok, %{status: :failed, error: :invalid_ash_state_changes}} =
             AgentServer.call(server, Machine.overwrite_signal!())

    assert {:ok, %{status: :committed}} = AgentServer.call(server, Machine.close_signal!())
    assert %{state: :closed, count: 1, lock_version: 2} = Ash.get!(Counter, row.id)
    assert {:ok, %{status: :failed}} = AgentServer.call(server, Machine.reopen_signal!())
    assert %{state: :closed, lock_version: 2} = Ash.get!(Counter, row.id)

    assert {:ok, %{state: %{fsm: %{current: :closed}}}} =
             Jido.Persistence.load_agent(@instance, Machine, row.id)
  end

  test "a row that disagrees with the FSM prevents admission", %{row: row} do
    server = start_agent(Machine, row.id)
    Ash.update!(row, %{state: :closed})

    assert {:ok, %{status: :failed, error: :ash_fsm_state_mismatch}} =
             AgentServer.call(server, Machine.close_signal!())

    assert %{agent_revision: 0} = AgentServer.snapshot(server)
  end

  test "a checkpoint conflict rolls back the row and a stale row skips the checkpoint", %{
    row: row
  } do
    commit = %{
      plugin_state: %{count: 1},
      runtime_input: %{row: row, ash_opts: [authorize?: true]},
      jido_persistence?: true
    }

    assert {:with_checkpoint, change} = State.before_commit(nil, commit, [])
    write = {State, change}
    key = "checkpoint/" <> row.id
    assert :ok = Adapter.compare_and_swap(key, :not_found, "current", @opts)
    stale = fn -> Adapter.compare_and_swap(key, "old", "new", @opts) end
    assert {:error, :conflict} = Adapter.commit_with(write, stale, @opts)

    interrupted = fn ->
      :ok = Adapter.compare_and_swap(key, "current", "candidate", @opts)
      raise "stop before commit"
    end

    assert {:error, :indeterminate} = Adapter.commit_with(write, interrupted, @opts)
    assert {:ok, "current", _} = Adapter.get(key, @opts)
    assert %{count: 0, lock_version: 1} = Ash.get!(Counter, row.id)
    Ash.update!(row, %{count: 2})

    assert {:error, {:rejected, :stale_ash_state}} =
             Adapter.commit_with(write, fn -> flunk("stale checkpoint") end, @opts)

    assert %{count: 2, lock_version: 2} = Ash.get!(Counter, row.id)
  end

  test "a durable caller must use a reference instead of an actor record", %{row: row} do
    server = start_agent(CounterAgent, row.id)

    assert {:ok, %{status: :failed, error: :invalid_actor_reference}} =
             AgentServer.call(server, CounterAgent.add_signal!(), context: %{ash: %{actor: row}})

    assert %{count: 0, lock_version: 1} = Ash.get!(Counter, row.id)
  end

  defp start_agent(module, id, mode \\ :create) do
    assert {:ok, server} = Jido.start_agent(@instance, module, id: id, persistence_mode: mode)
    assert :ok = AgentServer.await_ready(server)
    server
  end
end
