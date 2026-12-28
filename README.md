# AshJido

[![Hex.pm](https://img.shields.io/badge/hex-3.0.0--beta.1-blue.svg)](https://hex.pm/packages/ash_jido/3.0.0-beta.1)
[![Hex Docs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/ash_jido/3.0.0-beta.1/)
[![CI](https://github.com/agentjido/ash_jido/actions/workflows/ci.yml/badge.svg)](https://github.com/agentjido/ash_jido/actions/workflows/ci.yml)
[![License](https://img.shields.io/hexpm/l/ash_jido.svg)](https://github.com/agentjido/ash_jido/blob/main/LICENSE)
[![Ecosystem](https://img.shields.io/badge/ecosystem-jido.run-0ea5e9.svg)](https://jido.run/ecosystem)
[![Discord](https://img.shields.io/badge/discord-join-5865F2.svg?logo=discord&logoColor=white)](https://jido.run/discord)

AshJido is an Elixir integration library for Ash Framework applications whose
Jido agents and workflows need to call Ash. It compiles the Ash code interfaces
you choose into ordinary Jido Actions, so agents reuse your Ash validations,
policies, and data access instead of copying them into hand-written Actions.

AshJido connects Ash resources and actions to Jido and requires Jido, which Mix
installs with it. Use it when your application already uses Ash.
[Documentation](https://hexdocs.pm/ash_jido/3.0.0-beta.1/) · [Jido ecosystem](https://jido.run/ecosystem)

> **Status:** This README documents 3.0.0-beta.1, a prerelease for evaluation
> with Jido 3.0.0-beta.1. APIs can change before 3.0.0, and this release cannot
> be installed with Jido 3.0.0-beta.2 or later. For Jido 2.x applications, use
> the stable [AshJido 1.0.1](https://hexdocs.pm/ash_jido/1.0.1/).

## Why AshJido?

Without AshJido, each Ash action an agent calls needs a hand-written Jido
Action with its own schema, actor handling, result filtering, and error
mapping, which can drift from the Ash action. AshJido generates them instead.

- **One API for code and agents:** `expose` turns a code interface into a Jido
  Action. See the [Quick start](#quick-start).
- **Ash policies still decide:** the actor reaches Ash, and callers cannot turn
  authorization off. See [Pass the actor](#pass-the-actor-so-ash-policies-apply).
- **Safe results and errors:** only public, non-sensitive fields, and redacted
  errors. See [Handle failures](#handle-failures-as-jido-errors).
- **Reads under your control:** filters, sorts, and pages exist only where you
  allow them. See [List records](#list-records-with-filters-sorting-and-pages).
- **Native composition:** generated Actions run in `Jido.Flow` unchanged. See
  [Compose Ash calls in a Flow](#compose-ash-calls-in-a-jido-flow).
- **Ash as Jido's store and event source:** see [Store Agent checkpoints](#store-agent-checkpoints-in-an-ash-resource)
  and [Publish Signals](#publish-ash-changes-as-jido-signals).

## Requirements

- Elixir 1.18 or later and Ash 3.34.4 or later. Mix installs Jido
  3.0.0-beta.1, jido_action, jido_signal, and Zoi 0.18.7 with AshJido.
- An Ash data layer. The examples use the in-memory `Ash.DataLayer.Ets`.
  Durable Agent checkpoints need atomic updates, such as AshPostgres provides.

## Installation

Add AshJido to `deps/0` in `mix.exs`. Prereleases are pinned exactly:

```elixir
def deps do
  [
    {:ash_jido, "== 3.0.0-beta.1"}
  ]
end
```

Run `mix deps.get`. Recent Ash releases refuse to compile a `:string`
attribute until you choose how string length is counted, so add this to
`config/config.exs` if your project does not set it yet:

```elixir
import Config

config :ash, default_string_length_count: :codepoints
```

[`mix ash_jido.install`](https://hexdocs.pm/ash_jido/3.0.0-beta.1/Mix.Tasks.AshJido.Install.html)
is an Igniter alternative that adds the dependency and formatter settings.

## Quick start

This example defines an Ash resource and domain, exposes three code interfaces
to Jido, and runs the generated registration Action. It needs no database or
API key. The examples assume your application is `:my_app`; use your own name.

Add the domain to `config/config.exs`:

```elixir
config :my_app, ash_domains: [MyApp.Accounts]
```

Save this as `lib/my_app/accounts.ex`:

```elixir
defmodule MyApp.Accounts.User do
  use Ash.Resource, domain: MyApp.Accounts, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :email, :string, allow_nil?: false, public?: true
    attribute :api_token, :string, sensitive?: true, public?: true
  end

  actions do
    defaults [:read]

    create :register do
      accept [:name, :email]
      validate match(:email, ~r/@/)
      change set_attribute(:api_token, &Ash.UUID.generate/0)
    end
  end
end

defmodule MyApp.Accounts do
  use Ash.Domain, extensions: [AshJido]

  resources do
    resource MyApp.Accounts.User do
      define :register_user, action: :register
      define :get_user, action: :read, get_by: [:id]
      define :list_users, action: :read
    end
  end

  jido do
    expose :register_user
    expose :get_user
    expose :list_users, filters: [:email], sorts: [:name], pagination: [type: :offset]
  end
end
```

Save this as `quickstart.exs` and run `mix run quickstart.exs`:

```elixir
IO.inspect(AshJido.Info.action_modules(MyApp.Accounts))
#=> [MyApp.Accounts.Jido.RegisterUser, MyApp.Accounts.Jido.GetUser,
#=>  MyApp.Accounts.Jido.ListUsers]

{:ok, %{result: user, page: nil, metadata: nil}} =
  Jido.Exec.run(
    MyApp.Accounts.Jido.RegisterUser,
    %{name: "Ada", email: "ada@example.com"},
    %{ash: %{}}
  )

IO.inspect(user)
#=> %{id: "8ed52d14-96d6-41b1-bc82-157ede681ea3", name: "Ada", email: "ada@example.com"}
```

The `id` is a new UUID on each run. `api_token` is missing because it is
sensitive. The empty `ash` map runs the call with no actor, which this resource
allows because it has no policies. Ash's ETS data layer also logs each create
at debug level with every attribute, including `api_token`; that log comes from
Ash, not from the Action result.

## How it works

AshJido does its work at compile time. Each `expose` (or a resource-level
`action`) becomes one module that `use`s `Jido.Action`:

```text
Ash code interface      define :register_user, action: :register
  -> jido exposure      expose :register_user
  -> compile time       MyApp.Accounts.Jido.RegisterUser, with Zoi input and output schemas
  -> run time           Jido.Exec.run(action, params, %{ash: %{actor: actor, tenant: tenant}})
  -> Ash                the code interface on the fixed domain, with your policies
  -> result             {:ok, %{result: ..., page: ..., metadata: ...}} or {:error, jido_error}
```

- **Exposure.** `expose` names a public code interface. AshJido reads its
  resource, action, arguments, `get_by`, and defaults. `name:` changes the Jido
  Action name and `module_name:` changes the module. The default module is
  `<Domain>.Jido.<InterfaceName>`.
- **Schemas.** Inputs and outputs are static Zoi schemas mapped from Ash types.
  An unsupported custom Ash type fails at compile time unless the exposure
  gives a `schema_overrides` entry.
- **Context.** Ash options go under `context.ash`: `actor`, `tenant`, `scope`,
  `tracer`, `context`, `timeout`, and `authorize?: true`. Other keys are
  ignored. The domain is fixed at compile time, so passing `domain` or
  `authorize?: false` fails the call before Ash runs.
- **Result envelope.** Every success returns
  `%{result: result, page: page_or_nil, metadata: metadata_or_nil}`. Records
  become maps of their loaded, public, non-sensitive fields.
- **Errors.** Ash failures become Jido errors whose `details.reason` is
  `:invalid_input` (with messages per field in `details.fields`),
  `:not_found`, `:forbidden`, `:conflict`, `:timeout`, or `:internal`. They
  carry no changesets, queries, or sensitive input.
- **Descriptors.** `AshJido.Info.action_modules/1` lists the generated
  modules, and `AshJido.Info.descriptors/1` returns what each was built from.

Your application owns the resources, policies, data layer, Jido instance, and
Signal bus. AshJido owns the generated Actions, context checks, serialization,
error mapping, and the optional store and notifier. It adds no second Action,
Flow, Agent, or Signal runtime.

## Examples

Each example runs against 3.0.0-beta.1 in the project from the
[Quick start](#quick-start), with no database or API key. Data lives in ETS
and disappears when the script exits. Run scripts with `mix run <file>`.

### List records with filters, sorting, and pages

Read controls exist only when the exposure allows them. The Quick start's
`list_users` allows filtering by `email`, sorting by `name`, and offset pages.
Save this as `list.exs`:

```elixir
alias MyApp.Accounts.Jido.{ListUsers, RegisterUser}

for name <- ["Grace", "Ada", "Linus"] do
  params = %{name: name, email: "#{name}@example.com"}
  {:ok, _} = Jido.Exec.run(RegisterUser, params, %{ash: %{}})
end

page_params = %{sort: [%{field: :name, direction: :asc}], limit: 2, offset: 0, count: true}
{:ok, %{result: users, page: page}} = Jido.Exec.run(ListUsers, page_params, %{ash: %{}})
IO.inspect({Enum.map(users, & &1.name), page})
#=> {["Ada", "Grace"], %{count: 3, offset: 0, type: :offset, limit: 2, more?: true}}

{:ok, %{result: [grace]}} =
  Jido.Exec.run(ListUsers, %{filter: %{email: "Grace@example.com"}}, %{ash: %{}})

IO.inspect(grace.name)
#=> "Grace"

IO.inspect(Jido.Exec.run(ListUsers, %{filter: %{name: "Ada"}}, %{ash: %{}}) |> elem(0))
#=> :error
```

`name` is not in the `filters` allowlist, so the last call fails without
querying. AshJido passes allowed input to Ash's input APIs, which apply field
policies. [Getting started](https://hexdocs.pm/ash_jido/3.0.0-beta.1/getting-started.html)
covers `loads`, keyset pages, and the other exposure options.

### Handle failures as Jido errors

The generated schema rejects malformed input before Ash runs. Ash validation,
missing records, and forbidden context come back as Jido errors with a
`reason`. Save this as `errors.exs`:

```elixir
alias MyApp.Accounts.Jido.{GetUser, RegisterUser}

{:error, error} = Jido.Exec.run(RegisterUser, %{name: "Ada"}, %{ash: %{}})
IO.inspect(error.details.errors)
#=> [%{code: :required, message: "is required", path: [:email]}]

{:error, error} = Jido.Exec.run(RegisterUser, %{name: "Ada", email: "ada"}, %{ash: %{}})
IO.inspect(error.details)
#=> %{reason: :invalid_input, fields: %{email: ["must match ~r/@/"]}}

{:error, error} = Jido.Exec.run(GetUser, %{id: Ash.UUID.generate()}, %{ash: %{}})
IO.inspect(error.details)
#=> %{reason: :not_found}

no_auth = %{ash: %{authorize?: false}}
{:error, error} = Jido.Exec.run(GetUser, %{id: Ash.UUID.generate()}, no_auth)
IO.inspect({error.__struct__, error.details})
#=> {Jido.Action.Error.InternalError, %{reason: :internal}}
```

The second call reached Ash: the `validate match(:email, ~r/@/)` rule in the
resource rejected it. The last call never reached Ash, because a caller cannot
turn authorization off.
[`AshJido.Error`](https://hexdocs.pm/ash_jido/3.0.0-beta.1/AshJido.Error.html)
documents the mapping.

### Pass the actor so Ash policies apply

Policies stay in the Ash resource. This example adds a notes resource that
requires an actor to write and shows each actor only their own notes. Ash
policies need a SAT solver, so add `{:simple_sat, "~> 0.1"}` to your deps,
add `MyApp.Notes` to `:ash_domains`, and save this as `lib/my_app/notes.ex`:

```elixir
defmodule MyApp.Notes.Note do
  use Ash.Resource,
    domain: MyApp.Notes,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  attributes do
    uuid_primary_key :id
    attribute :text, :string, allow_nil?: false, public?: true
    attribute :owner_id, :string, allow_nil?: false, public?: true
  end

  actions do
    defaults [:read]

    create :write do
      accept [:text]
      change set_attribute(:owner_id, actor(:id))
    end
  end

  policies do
    policy action_type(:create), do: authorize_if(actor_present())
    policy action_type(:read), do: authorize_if(expr(owner_id == ^actor(:id)))
  end
end

defmodule MyApp.Notes do
  use Ash.Domain, extensions: [AshJido]

  resources do
    resource MyApp.Notes.Note do
      define :write_note, action: :write
      define :list_notes, action: :read
    end
  end

  jido do
    expose :write_note
    expose :list_notes
  end
end
```

Save this as `policies.exs`:

```elixir
alias MyApp.Notes.Jido.{ListNotes, WriteNote}

ada = %{ash: %{actor: %{id: "ada"}}}
grace = %{ash: %{actor: %{id: "grace"}}}

{:ok, _} = Jido.Exec.run(WriteNote, %{text: "Ada's note"}, ada)

{:error, error} = Jido.Exec.run(WriteNote, %{text: "No actor"}, %{ash: %{}})
IO.inspect(error.details)
#=> %{reason: :forbidden}

{:ok, %{result: ada_notes}} = Jido.Exec.run(ListNotes, %{}, ada)
{:ok, %{result: grace_notes}} = Jido.Exec.run(ListNotes, %{}, grace)
IO.inspect({Enum.map(ada_notes, & &1.text), grace_notes})
#=> {["Ada's note"], []}
```

Put the signed-in user, or the user an agent acts for, in `actor`, and the
tenant in `tenant` for a multitenant resource. Keep them in the execution
context rather than in Agent state. Ash's
[Policies guide](https://hexdocs.pm/ash/policies.html) covers policy checks and
field policies.

### Compose Ash calls in a Jido Flow

Generated Actions are normal Jido Actions, so a `Jido.Flow` step can call one
directly. Here the second step reads the ID from the first step's result
envelope. Save this as `flow.exs`:

```elixir
defmodule MyApp.Flows.RegisterAndFetch do
  use Jido.Flow, name: "register_and_fetch"

  flow do
    step "register",
      action: MyApp.Accounts.Jido.RegisterUser,
      params: %{name: input(:name), email: input(:email)}

    step "fetch",
      action: MyApp.Accounts.Jido.GetUser,
      params: %{id: result("register", [:result, :id])}

    output result("fetch")
  end
end

{:ok, %{result: user}} =
  Jido.Exec.run(
    MyApp.Flows.RegisterAndFetch,
    %{name: "Ada", email: "ada@example.com"},
    %{ash: %{}}
  )

IO.inspect(Map.take(user, [:name, :email]))
#=> %{name: "Ada", email: "ada@example.com"}
```

The Flow passes its context, including `ash`, to every step. Each step is a
separate Ash call with its own transaction, so a later failure does not roll
back an earlier step. Put work that must be atomic in one Ash action, or add
compensation to the Flow.
[Jido Flow composition](https://hexdocs.pm/ash_jido/3.0.0-beta.1/flow.html)
covers parallel steps and failure rules.

### Expose a resource action without a code interface

When an action has no domain code interface, declare it on the resource. The
modules go under `<Resource>.Jido`. In 3.0.0-beta.1 this form only sees
actions you declare explicitly, not ones added by `defaults`. Add
`MyApp.Catalog` to `:ash_domains` and save this as `lib/my_app/catalog.ex`:

```elixir
defmodule MyApp.Catalog.Product do
  use Ash.Resource,
    domain: MyApp.Catalog,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshJido]

  attributes do
    uuid_primary_key :id
    attribute :title, :string, allow_nil?: false, public?: true
  end

  actions do
    read :read, primary?: true
    create :create, accept: [:title]
  end

  jido do
    action :create
    action :read
  end
end

defmodule MyApp.Catalog do
  use Ash.Domain

  resources do
    resource MyApp.Catalog.Product
  end
end
```

Save this as `fallback.exs`:

```elixir
alias MyApp.Catalog.Product

IO.inspect(AshJido.Info.action_modules(Product))
#=> [MyApp.Catalog.Product.Jido.Create, MyApp.Catalog.Product.Jido.Read]

{:ok, _} = Jido.Exec.run(Product.Jido.Create, %{title: "Mug"}, %{ash: %{}})
{:ok, %{result: products}} = Jido.Exec.run(Product.Jido.Read, %{}, %{ash: %{}})
IO.inspect(Enum.map(products, & &1.title))
#=> ["Mug"]
```

Prefer domain exposures when a code interface exists: they keep the public API
in one place. [Getting started](https://hexdocs.pm/ash_jido/3.0.0-beta.1/getting-started.html#6-use-a-resource-fallback-when-needed)
shows identities and input allowlists on resource actions.

### Publish Ash changes as Jido Signals

`AshJido.Notifier` publishes a Jido Signal to a `Jido.Signal.Bus` after an Ash
action succeeds. Generated Actions don't emit a second event. Your application
starts the bus; the script below starts one with `start_link/1`. Add
`MyApp.Blog` to `:ash_domains` and save this as `lib/my_app/blog.ex`:

```elixir
defmodule MyApp.Blog.Post do
  use Ash.Resource,
    domain: MyApp.Blog,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshJido],
    notifiers: [AshJido.Notifier]

  attributes do
    uuid_primary_key :id
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :body, :string, public?: true
  end

  actions do
    create :create, accept: [:title, :body]
  end

  jido do
    signal_bus :blog_bus
    publish :create, "blog.post.created", include: [:id, :title], metadata: [:actor]
  end
end

defmodule MyApp.Blog do
  use Ash.Domain, extensions: [AshJido]

  resources do
    resource MyApp.Blog.Post do
      define :create_post, action: :create
    end
  end

  jido do
    expose :create_post
  end
end
```

Save this as `signals.exs`:

```elixir
{:ok, _bus} = Jido.Signal.Bus.start_link(name: :blog_bus)
{:ok, _subscription} = Jido.Signal.Bus.subscribe(:blog_bus, "blog.post.*")

{:ok, _} =
  Jido.Exec.run(
    MyApp.Blog.Jido.CreatePost,
    %{title: "Hello", body: "First post"},
    %{ash: %{actor: %{id: "user-1"}}}
  )

receive do
  {:signal, signal} -> IO.inspect(Map.take(signal, [:type, :source, :data]))
after
  1_000 -> IO.puts("no signal")
end
#=> %{
#=>   type: "blog.post.created",
#=>   source: "/ash/post/create/create",
#=>   data: %{id: "6499337f-b85c-487a-b542-3e3ad556efb0", title: "Hello",
#=>           ash_jido: %{actor_id: "user-1"}}
#=> }
```

`body` is not in the Signal because the publication includes only `id` and
`title`. The Signal is sent after the Ash action completes; it is not a
transactional outbox, and a bus failure does not undo the change.
[Jido Signal publications](https://hexdocs.pm/ash_jido/3.0.0-beta.1/signals.html)
covers conditions, `:changes_only`, and telemetry.

### Store Agent checkpoints in an Ash resource

`AshJido.Persistence.Adapter` lets a Jido instance save Agent checkpoints in
an Ash resource you own, using atomic compare-and-swap. `persistence_store()`
adds the key, value, and write-token fields and private actions. This example
uses ETS, so checkpoints last only while the BEAM runs; production needs a
shared data layer such as AshPostgres. Add `MyApp.Infrastructure` to
`:ash_domains` and save this as `lib/my_app/infrastructure.ex`:

```elixir
defmodule MyApp.Infrastructure.JidoStore do
  use Ash.Resource,
    domain: MyApp.Infrastructure,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshJido]

  jido do
    persistence_store()
  end
end

defmodule MyApp.Infrastructure do
  use Ash.Domain

  resources do
    resource MyApp.Infrastructure.JidoStore
  end
end

defmodule MyApp.Jido do
  use Jido,
    otp_app: :my_app,
    persistence: {AshJido.Persistence.Adapter, resource: MyApp.Infrastructure.JidoStore}
end

defmodule MyApp.Visits.Record do
  use Jido.Action, name: "record_visit", schema: Zoi.object(%{})

  @impl true
  def run(_params, %{agent_state: state}), do: {:ok, %{visits: state.visits + 1}}
end

defmodule MyApp.Visits.Counter do
  use Jido.Agent, name: "visit_counter"

  agent do
    schema Zoi.object(%{visits: Zoi.integer() |> Zoi.default(0)})
  end

  routes do
    signal_source "/visits"

    route "visit.recorded", MyApp.Visits.Record do
      define :record
    end
  end
end
```

Save this as `checkpoints.exs`. In an application, add `MyApp.Jido` to your
supervision tree instead of calling `start_link/0`.

```elixir
{:ok, _} = MyApp.Jido.start_link()

{:ok, pid} = MyApp.Jido.start_agent(MyApp.Visits.Counter, id: "home-page")
{:ok, _} = MyApp.Visits.Counter.record(pid)
{:ok, _} = MyApp.Visits.Counter.record(pid)

:ok = MyApp.Jido.hibernate(pid)
checkpoints = Ash.count!(MyApp.Infrastructure.JidoStore)
IO.inspect({MyApp.Jido.whereis_agent("home-page"), checkpoints})
#=> {nil, 1}

{:ok, restored} = MyApp.Jido.thaw(MyApp.Visits.Counter, "home-page")
IO.inspect(Jido.AgentServer.snapshot(restored).agent.state)
#=> %{visits: 2}
```

`hibernate/1` wrote the checkpoint to the Ash resource and stopped the Agent.
`thaw/2` read it back into a new process. The adapter never writes with a
separate read and write, and a conflicting write returns `{:error, :conflict}`.
[Ash persistence adapter](https://hexdocs.pm/ash_jido/3.0.0-beta.1/persistence.html)
covers the table migration, AshPostgres setup, and deployment rules.

## When to use something else

- If your application does not run Jido, call your Ash code interfaces
  directly. AshJido only adds value when Jido Actions, Flows, or Agents make
  the calls.
- If you want a language model to call Ash actions as tools, or to serve them
  over MCP, without adopting Jido's runtime, use
  [AshAi](https://hexdocs.pm/ash_ai/). Choose AshJido when Jido Agents and Flows
  run the work.
- If your application uses Jido 2.x, use
  [AshJido 1.0.1](https://hexdocs.pm/ash_jido/1.0.1/). Version 3 targets only
  Jido 3.

## Documentation

Start here:

- [Getting started](https://hexdocs.pm/ash_jido/3.0.0-beta.1/getting-started.html)
  walks through exposures, read controls, every exposure option, and errors.
- [Migrate to version 3](https://hexdocs.pm/ash_jido/3.0.0-beta.1/v3-migration.html)
  maps AshJido 1.x declarations, calls, and Signal payloads to version 3.
- [`AshJido` module reference](https://hexdocs.pm/ash_jido/3.0.0-beta.1/AshJido.html)
  documents the `jido` DSL for domains and resources.

Use Ash with Jido:

- [Jido Flow composition](https://hexdocs.pm/ash_jido/3.0.0-beta.1/flow.html)
  covers sequential and parallel steps and transaction boundaries.
- [Ash persistence adapter](https://hexdocs.pm/ash_jido/3.0.0-beta.1/persistence.html)
  sets up an AshPostgres-backed Agent store.
- [Jido Signal publications](https://hexdocs.pm/ash_jido/3.0.0-beta.1/signals.html)
  configures notifier publications and payloads.

## Versions and support

- **Release lines:** 3.0.0-beta.1 is the current prerelease, for Jido 3
  (`{:ash_jido, "== 3.0.0-beta.1"}`). 1.0.1 is the current stable release, for
  Jido 2.x (`{:ash_jido, "~> 1.0"}`).
- **Versioning:** AshJido follows Semantic Versioning. A 3.0 beta can change
  APIs from the previous beta; the
  [changelog](https://hexdocs.pm/ash_jido/3.0.0-beta.1/changelog.html) lists
  each release's changes.
- **Elixir and OTP:** AshJido requires Elixir `~> 1.18`. CI for this release
  line runs Elixir 1.18 to 1.20 on OTP 27 to 29.
- **Fixes:** 3.0 work lands on `main` and ships in the next prerelease;
  earlier prereleases are not patched. The 1.x line is maintained on the
  [`v2.x` branch](https://github.com/agentjido/ash_jido/tree/v2.x), gets
  security fixes in new patch releases, and stays supported for the
  foreseeable future, with no planned end date.
- **Security:** report vulnerabilities privately as described in the
  [security policy](https://github.com/agentjido/ash_jido/blob/main/SECURITY.md),
  never in a public issue.

## Community and contributing

Ask questions on [Discord](https://jido.run/discord), and report bugs in
[GitHub issues](https://github.com/agentjido/ash_jido/issues). Read
[CONTRIBUTING.md](https://github.com/agentjido/ash_jido/blob/main/CONTRIBUTING.md)
before opening a pull request.

## License

AshJido is released under the
[Apache License 2.0](https://github.com/agentjido/ash_jido/blob/main/LICENSE).
