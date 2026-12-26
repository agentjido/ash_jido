# AshJido

[![Hex.pm](https://img.shields.io/hexpm/v/ash_jido.svg)](https://hex.pm/packages/ash_jido)
[![Hex Docs](https://img.shields.io/badge/hex-docs-lightgreen.svg)](https://hexdocs.pm/ash_jido/)
[![CI](https://github.com/agentjido/ash_jido/actions/workflows/ci.yml/badge.svg)](https://github.com/agentjido/ash_jido/actions/workflows/ci.yml)
[![License](https://img.shields.io/hexpm/l/ash_jido.svg)](https://github.com/agentjido/ash_jido/blob/main/LICENSE)

AshJido compiles selected Ash APIs into native Jido v3 Actions. It keeps Ash as the source of business rules, authorization, and data access. It uses Jido for execution, Flow orchestration, Agents, and persistence lifecycle.

## Main features

- Domain-first compilation from Ash code interfaces
- Resource action fallback for APIs that do not have code interfaces
- Static Zoi input and output schemas
- Native execution with `Jido.Exec`
- Native composition with `Jido.Flow`
- Fixed compile-time domains and namespaced Ash context
- Public, non-sensitive result serialization
- Explicit filter, sort, load, and pagination allowlists
- Ash-backed Jido persistence with atomic compare-and-swap
- Ash notifier publications to a Jido Signal bus

AshJido does not add a second Action, Flow, Agent, or Signal runtime.

## Installation

AshJido 3.0.0-beta.1 requires Zoi 0.18.7. Jido 3.0.0-beta.3 requires
Zoi `~> 0.19.0`. Mix cannot install these two releases together.

`main` uses a Git commit of Jido that includes the pre-commit API
and `Jido.Joi.Adapter`. See the [Hex release check](CONTRIBUTING.md#v3-hex-release-check)
for the release order and the test for a new application.

For applications that use a compatible version of Jido with the published
AshJido beta, add AshJido to `mix.exs`.

```elixir
def deps do
  [
    {:ash_jido, "~> 3.0.0-beta.1"}
  ]
end
```

Or use Igniter:

```bash
mix igniter.install ash_jido
```

This README documents version 3 on `main`. Hex `3.0.0-beta.1` predates the
Joi adapters, Agent resources, Ash-backed Agent state and actor references.
To use them before the next Hex release, depend on `main`:

```elixir
{:ash_jido, github: "agentjido/ash_jido", branch: "main"}
```

`main` pins the consolidated `jido` package to a GitHub commit that includes
the pre-commit API. Publishing it on Hex requires a Jido Hex release with that
API. AshJido 1.x for Jido 2 is maintained on the `v2.x` branch.

To expose live Jido Agents through Ash, see the [Agent resource guide](guides/agent-resource.md).

## Define the Ash API

Define normal Ash actions and public domain code interfaces:

```elixir
defmodule MyApp.Accounts.User do
  use Ash.Resource,
    domain: MyApp.Accounts,
    data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :email, :string, allow_nil?: false, public?: true
    attribute :secret, :string, sensitive?: true
  end

  actions do
    defaults [:read]

    create :register do
      accept [:name, :email]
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

    expose :list_users,
      filters: [:email],
      sorts: [:name],
      pagination: [type: :offset, max_page_size: 100]
  end
end
```

This creates these normal Jido Actions:

- `MyApp.Accounts.Jido.RegisterUser`
- `MyApp.Accounts.Jido.GetUser`
- `MyApp.Accounts.Jido.ListUsers`

`AshJido.Info.action_modules(MyApp.Accounts)` lists them, and
`AshJido.Info.descriptors/1` returns their compiled descriptors.

## Run a generated Action

```elixir
{:ok, output} =
  Jido.Exec.run(
    MyApp.Accounts.Jido.RegisterUser,
    %{name: "Ada", email: "ada@example.com"},
    %{ash: %{actor: current_user}}
  )

%{
  result: %{id: id, name: "Ada", email: "ada@example.com"},
  page: nil,
  metadata: nil
} = output
```

The domain is part of the generated descriptor. Run-time context can contain these `context.ash` values:

- `actor`
- `tenant`
- `scope`
- `tracer`
- `context`
- `timeout`
- `authorize?: true`

Pass the caller's Ash actor as `actor`, and a `tenant` for a multitenant
resource. This domain has no policies, so `%{}` also works.

A caller cannot supply a different domain or set `authorize?: false`. Either
key makes the call return `{:error, %Jido.Error.InternalError{}}` without
running the Ash action. Other keys are ignored.

When the Ash action fails, the call returns `{:error, error}` with a redacted
Jido error. Match on `error.details.reason`:

- `:invalid_input`, with field messages in `error.details.fields`
- `:not_found`
- `:forbidden`
- `:conflict`
- `:timeout`
- `:internal`

## Reuse Ash declarations in Joi

`Jido.Joi` is Jido's schema facade. Joi schemas are ordinary Zoi schemas, so
these adapters build the same kind of schema as generated Actions. Use them in
Jido Actions or other Joi schemas.

```elixir
alias Jido.Joi

schema = Joi.object(%{
  quantity: Joi.from!(AshJido.Type, :integer, min: 1),
  state: Joi.from!(AshJido.Type, MyApp.Status),
  contact: Joi.from!(AshJido.TypedStruct, MyApp.Contact)
})
```

Use `Joi.from/3` to receive a result tuple. Wrap fields with `Joi.optional/1`
or `Joi.nullable/1` when needed. The type adapter reuses the Action mapper.
It supports integer and float bounds, string lengths and patterns, atom
choices and array lengths and item constraints. Typed structs project to maps.
Use a nonempty list of atoms for `one_of`. A string pattern can be a regex,
a pattern string or a `{pattern, flags}` tuple. Each constraint key must
occur once and have a non-nil value.

Ash normalizes numeric bounds before the adapter builds a schema. Strict
Joi parsing of `:float` requires a float. To accept an integer as a float,
use `Joi.parse(schema, value, coerce: true)`.

The projection describes acceptable input. A string enum may stay a string,
and whitespace stays intact. Ash casts the final values and enforces domain
constraints, defaults and authorization. Do not use a projected schema alone
as proof of a valid resource change.

## Stable contracts

Generated Actions use static Zoi schemas. Unsupported custom Ash types fail at compile time unless the exposure supplies a `schema_overrides` entry.

All successful calls return this shape:

```elixir
%{
  result: result,
  page: page_or_nil,
  metadata: metadata_or_nil
}
```

Ash resource structs become maps. The serializer includes public, non-sensitive fields only. It omits unloaded and forbidden fields.

## Resource fallback

Use the extension on a resource when a code interface is not available:

```elixir
defmodule MyApp.Accounts.User do
  use Ash.Resource,
    domain: MyApp.Accounts,
    extensions: [AshJido]

  # Attributes and actions as above.

  jido do
    action :register
    action :read, name: "list_users"
  end
end
```

This form generates modules under `MyApp.Accounts.User.Jido`.

## Jido Flow

Generated modules are normal Jido Actions. Use them directly in `Jido.Flow`:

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

Jido.Exec.run(
  MyApp.Flows.RegisterAndFetch,
  %{name: "Ada", email: "ada@example.com"},
  %{ash: %{actor: current_user}}
)
```

AshJido does not provide a Flow wrapper. Flow steps keep separate Ash transaction boundaries. Design compensation in the Flow when a later step can fail.

## More guides

- [Getting started](guides/getting-started.md)
- [Jido Flow composition](guides/flow.md)
- [Live Agent resources](guides/agent-resource.md)
- [Ash persistence adapter](guides/persistence.md)
- [Jido Signal publications](guides/signals.md)
- [Migration from AshJido v1](guides/v3-migration.md)
- [Usage rules](usage-rules.md)
