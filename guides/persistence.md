# Ash persistence adapter

`AshJido.Persistence.Adapter` implements `Jido.Persistence.Store`, the Jido v3 byte-store contract with a user-owned Ash resource.

Jido owns checkpoint encoding, record keys, revisions, tombstones, activation, hibernation, and recovery. AshJido stores only opaque binary keys and values.

## Define a store resource

```elixir
defmodule MyApp.JidoStore do
  use Ash.Resource,
    domain: MyApp.Infrastructure,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshJido]

  postgres do
    table "jido_store"
    repo MyApp.Repo
  end

  jido do
    persistence_store()
  end
end
```

The transformer adds this private contract:

- binary primary key `:key`
- binary value `:value`
- binary compare-and-swap token `:write_token`
- fixed private read, create, atomic update, and destroy actions

Do not add public APIs for these fields. The adapter disables Ash authorization for this private infrastructure resource.

The data layer must support reads, creates, upserts, query updates, query destroys, and atomic updates. Compilation can succeed for any Ash data layer, but `AshJido.Persistence.StoreInfo.validate/1` rejects a resource that cannot meet the contract.

## Create the table

Create a migration with equivalent storage:

```elixir
create table(:jido_store, primary_key: false) do
  add :key, :binary, primary_key: true, null: false
  add :value, :binary, null: false
  add :write_token, :binary, null: false
end
```

Use the normal AshPostgres migration workflow for the application. AshJido does not own the repository or run migrations.

## Configure Jido

```elixir
defmodule MyApp.Jido do
  use Jido,
    otp_app: :my_app,
    persistence: {
      AshJido.Persistence.Adapter,
      resource: MyApp.JidoStore
    }
end
```

The adapter also accepts `:domain`, `:tenant`, `:context`, and `:timeout`. The resource domain is used when `:domain` is not present.

## Atomic behavior

`get/2` returns the stored bytes and an opaque write token from one read. `compare_and_swap/4` changes the value and token in one atomic query update.

- `:not_found` creates only when the key is absent.
- `{:token, token}` matches the token from the last read.
- A binary expected value compares the stored bytes.
- A mismatch returns `{:error, :conflict}` and does not write.
- An unknown write result returns an indeterminate error.

The adapter never implements compare-and-swap as a separate read and write.

`put/3` and `delete/2` are unconditional maintenance operations. Jido checkpoint commits use `compare_and_swap/4`.

## Deployment rules

- Use a shared database for Agents that can run on more than one node.
- Ensure that all writers use a data layer with real atomic query updates.
- Keep the table and repository under application supervision.
- Treat an indeterminate write as a stop condition. Restore before another Action runs.
- Test conflict behavior against the production data layer before deployment.

The ETS data layer is useful for unit tests. It is not a durable production store.

## Use a resource row as Agent state

Declare the resource in the Agent's `state` block.

```elixir
use Jido.Agent, name: "counter"
import AshJido.State, only: [ash: 1]

state do
  ash MyApp.Counter
end
```

This declaration registers the plugin. Use it as the only state declaration
in the block.

Use the row's primary key as the Agent ID. The Plugin reads the row at Turn
admission. Read it in an Action through
`context.plugin_inputs[AshJido.State].runtime.row` and return
`AshJido.State.update(attrs)` as a Directive to propose a change. The resource's
primary update action must always apply `optimistic_lock(:lock_version)`.
A stale proposal fails the Turn. In memory, the Plugin writes the row
before Jido publishes the new state.

For durable writes, use `AshJido.Persistence.Adapter`. Configure the row
and the checkpoint resource to use the same AshPostgres or AshSqlite Repo
for reads and writes. For SQLite, enable write transactions with
`write_transactions?/0` on the Repo. A separate read Repo or a Repo override
in the request context prevents the commit. The adapter runs the authorized update and the conditional
checkpoint write in one transaction. A stale row or checkpoint rolls back
both writes. Stores without transaction support can still serve reads.
Keep network calls and other external effects outside the transaction.

When an actor is required, build the caller context with
`AshJido.ActorScope.caller_context/2`. A waiting Turn stores the lock
version. On recovery, Jido repeats the authorized read and checks the
version before execution. Keep credentials out of Signals, caller context,
Action results and Directives.

## Bind an FSM to an attribute

Use the two-argument declaration in an Agent with a state machine.

```elixir
use Jido.Agent, name: "job", plugins: [Jido.Plugin.FSM]
import AshJido.State, only: [ash: 2]

state do
  ash MyApp.Job, fsm: :state
end
```

Create the row with the same initial state as the FSM. The attribute
must be a required atom with a `:one_of` constraint that includes all
machine states. The primary update action must accept this attribute.
Use a resource policy to restrict updates. The Plugin sets
`:ash_jido_state` to `true` in the action context. Keep actor checks in
place because trusted callers can set context too.

The Plugin rejects a mismatch at admission. The FSM selects each
transition. The Plugin copies its final state to the attribute, together
with any fields proposed by one `update/1` Directive. The Directive cannot
set the bound attribute, primary key or lock version. Query the attribute
with normal Ash filters.

See the [database tests](../ash_jido_consumer/test/integration/durable_state_test.exs)
for a complete Agent, a waiting Turn and a failed checkpoint.
