defmodule AshJido.AshStateTest do
  use ExUnit.Case, async: true

  alias AshJido.AshStateTest.{Add, AdmissionBarrier, Checkpoint, Repo, Row, SplitRead, UnlockedRow}
  alias AshJido.Persistence.Adapter
  alias AshJido.State
  alias Jido.AgentServer
  alias Jido.AgentServer.TurnResult

  # The ash state DSL compiles this Agent, so it stays here where coverage sees
  # that compilation. The other fixtures are in test/support.
  defmodule Counter do
    use Jido.Agent, name: "ash_state_counter"
    import AshJido.State, only: [ash: 1]

    state do
      ash(Row)
    end

    # Pause after the state plugin has read the row in the conflict test.
    Jido.Agent.DSL.register_plugin!(AdmissionBarrier, __ENV__)

    routes do
      signal_source "/test/ash-state"

      route "ash_state.add", Add, as: :add do
        state(:unchanged)
      end

      route "ash_state.read", as: :read do
        action _params, context: context do
          {:ok, %{count: context.plugin_inputs[State].runtime.row.count}}
        end

        state(:unchanged)
        reply("ash_state.current", from: output())
      end
    end
  end

  @moduletag :tmp_dir
  setup %{tmp_dir: path} do
    start_supervised!({Repo, database: Path.join(path, "ash_state.db"), pool_size: 1})

    Ecto.Adapters.SQL.query!(Repo, """
    CREATE TABLE counters (
      id BLOB PRIMARY KEY NOT NULL,
      count INTEGER NOT NULL,
      lock_version INTEGER NOT NULL
    )
    """)

    Ecto.Adapters.SQL.query!(Repo, """
    CREATE TABLE checkpoints (
      key BLOB PRIMARY KEY NOT NULL,
      value BLOB NOT NULL,
      write_token BLOB NOT NULL
    )
    """)

    %{row: Ash.create!(Row, %{count: 10})}
  end

  test "a durable SQLite turn commits the row and checkpoint together", %{row: row} do
    server = start_counter(row.id, {Adapter, resource: Checkpoint})

    assert {:ok, %TurnResult{status: :committed, durability: :durable}} = AgentServer.call(server, add_signal(2))
    assert %{count: 12, lock_version: 2} = Ash.get!(Row, row.id)
    assert [[n]] = Repo.query!("SELECT count(*) FROM checkpoints").rows
    assert n > 0
  end

  test "a SQLite checkpoint conflict rolls back the authorized row update", %{row: row} do
    opts = [resource: Checkpoint]
    assert :ok = Adapter.put("job", "original", opts)

    update = fn ->
      Ash.update!(row, %{count: 50})
      :ok
    end

    checkpoint = fn ->
      assert Ash.get!(Row, row.id).count == 50
      Adapter.compare_and_swap("job", "stale", "replacement", opts)
    end

    assert {:error, :conflict} = Adapter.commit_with({State, {Row, update}}, checkpoint, opts)
    assert %{count: 10, lock_version: 1} = Ash.get!(Row, row.id)
    assert {:ok, "original", _} = Adapter.get("job", opts)
  end

  test "a mismatched data layer, split reads and Repo overrides fail before either callback" do
    callback = fn -> send(self(), :called) end

    for {row, opts} <- [{UnlockedRow, []}, {SplitRead, []}, {Row, [context: %{data_layer: %{repo: Repo}}]}] do
      assert {:error, {:rejected, :ash_state_requires_shared_sqlite_repo}} =
               Adapter.commit_with({State, {row, callback}}, callback, [resource: Checkpoint] ++ opts)

      refute_received :called
    end
  end

  test "a stale proposal fails and the next Turn reads the newer row", %{row: row} do
    server = start_counter(row.id)

    assert {:ok, %TurnResult{status: :committed}} = AgentServer.call(server, add_signal(2))
    assert %{count: 12, lock_version: 2} = row = Ash.get!(Row, row.id)

    pending = AgentServer.submit(server, add_signal(2), context: %{writer: self()})
    assert_receive {:row_loaded, admission}, 2_000
    assert %{count: 40, lock_version: 3} = Ash.update!(row, %{count: 40})
    send(admission, :write_finished)

    assert {:ok, %TurnResult{status: :failed, error: :stale_ash_state}} = AgentServer.await(pending)
    assert %{count: 40, lock_version: 3} = Ash.get!(Row, row.id)

    assert {:ok, %TurnResult{status: :committed}} = AgentServer.call(server, add_signal(2))
    assert %{count: 42, lock_version: 4} = Ash.get!(Row, row.id)
  end

  test "the file store allows reads and rejects durable row writes", %{row: row, tmp_dir: path} do
    server = start_counter(row.id, {Jido.Persistence.File, path: Path.join(path, "jido")})

    assert {:ok, %TurnResult{status: :failed, durability: :durable, error: :checkpoint_transaction_not_supported}} =
             AgentServer.call(server, add_signal(2))

    assert {:ok, %TurnResult{status: :committed, durability: :durable, reply: %{data: %{count: 10}}}} =
             AgentServer.call(server, Counter.read_signal!())

    assert %{count: 10, lock_version: 1} = Ash.get!(Row, row.id)
  end

  defp add_signal(by), do: Counter.add_signal!(%{by: by})

  defp start_counter(id, persistence \\ false) do
    start_supervised!({Jido, name: __MODULE__.Instance, namespace: "test/ash-state", persistence: persistence})
    assert {:ok, server} = Jido.start_agent(__MODULE__.Instance, Counter, id: id)
    assert :ok = AgentServer.await_ready(server)
    server
  end
end

defmodule AshJido.AshStateDslTest do
  # Compile-time checks need no database, so they run apart from the Turn tests.
  use ExUnit.Case, async: true

  alias AshJido.AshStateTest.{Counter, Row, UnlockedRow}
  alias AshJido.State

  test "the primary update action must apply optimistic locking" do
    assert_raise Spark.Error.DslError, ~r/invalid_ash_state_resource/, fn ->
      Code.compile_string("""
      defmodule #{inspect(__MODULE__.UnlockedCounter)} do
        use Jido.Agent, name: "unlocked_counter"
        import AshJido.State, only: [ash: 1]

        state do
          ash #{inspect(UnlockedRow)}
        end
      end
      """)
    end
  end

  test "ash must appear inside the Agent state block" do
    assert_raise CompileError, ~r/declare ash inside the Agent's state block/, fn ->
      Code.compile_string("""
      defmodule #{inspect(__MODULE__.AshOutsideState)} do
        use Jido.Agent, name: "ash_outside_state"
        import AshJido.State, only: [ash: 1]

        ash #{inspect(Row)}
      end
      """)
    end
  end

  test "ash rejects other state declarations" do
    for declaration <- ["schema Jido.Joi.object(%{})", "initial_state %{}", "ecto #{inspect(Row)}"] do
      assert_raise Spark.Error.DslError, ~r/ash cannot be combined/, fn ->
        Code.compile_string("""
        defmodule #{inspect(__MODULE__.ConflictingState)} do
          use Jido.Agent, name: "ash_conflicting_state"
          import AshJido.State, only: [ash: 1]

          state do
            ash #{inspect(Row)}
            #{declaration}
          end
        end
        """)
      end
    end
  end

  test "a bound attribute requires a compatible FSM" do
    assert {:error, :invalid_ash_fsm_binding} = State.verify(%{resource: Row, fsm: :count}, Counter.definition())
  end
end
