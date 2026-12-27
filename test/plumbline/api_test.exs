# Plumbline requires Elixir 1.20. Older test lanes do not load it, so these
# contracts compile to nothing there. On 1.20 a missing Plumbline fails to compile.
unless Version.match?(System.version(), "~> 1.20") do
  defmodule Plumbline.APICase do
    @moduledoc false
    defmacro __using__(_opts), do: quote(do: import(Plumbline.APICase))
    defmacro public_api(_module, _block), do: nil
  end
end

defmodule AshJido.PublicAPITest do
  use Plumbline.APICase, async: true

  public_api AshJido do
    @spec version() :: String.t()
    @macro jido: 1
  end

  public_api AshJido.ActionDescriptor do
    @struct action_type: :required,
            ash_action: :required,
            config: :optional,
            domain: :required,
            fingerprint: :required,
            id: :required,
            identity: :optional,
            input_schema: :required,
            load: :optional,
            module: :required,
            name: :required,
            output_schema: :required,
            primary_key: :optional,
            resource: :required,
            result_cardinality: :optional,
            select: :optional,
            source: :optional
    @type t() :: %AshJido.ActionDescriptor{
            action_type: atom(),
            ash_action: atom(),
            config: map() | struct(),
            domain: module(),
            fingerprint: String.t(),
            id: String.t(),
            identity: [atom()] | atom() | nil,
            input_schema: Zoi.schema(),
            load: term(),
            module: module(),
            name: String.t(),
            output_schema: Zoi.schema(),
            primary_key: [atom()],
            resource: module(),
            result_cardinality: :many | :one | :value,
            select: term(),
            source: term()
          }
  end

  public_api AshJido.ActorScope do
    @callback reference(actor :: term(), context :: map()) ::
                {:error, term()} | {:ok, actor_reference()}
    @callback resolve_actor(actor_reference(), context :: map()) ::
                {:error, term()} | {:ok, Ash.Resource.Record.t()}
    @spec caller_context(term(), term()) ::
            {:error, :invalid_tenant | :invalid_actor_reference} | {:ok, map()}
    @type actor_reference() :: %{type: String.t(), id: String.t()}
  end

  public_api AshJido.Agent do
    @macro jido_agent: 1
  end

  public_api AshJido.Error do
    @spec extract_field_errors(term()) :: %{optional(atom()) => [String.t()]}
    @spec from_ash(term()) :: Exception.t()
  end

  public_api AshJido.Info do
    @spec action_modules(module()) :: [module()]
    @spec descriptors(module()) :: [AshJido.ActionDescriptor.t()]
    @spec jido(dsl_or_extended :: map() | module()) :: [struct()]
    @spec jido_options(dsl_or_extended :: map() | module()) :: %{required(atom()) => any()}
    @spec jido_signal_bus!(dsl_or_extended :: map() | module()) :: atom() | mfa() | no_return()
    @spec jido_signal_bus(dsl_or_extended :: map() | module()) :: :error | {:ok, atom() | mfa()}
    @spec publications(Ash.Resource.t()) :: :error | {:ok, [AshJido.Publication.t()]}
    @spec signal_bus(Ash.Resource.t()) :: :error | {:ok, atom() | mfa()}
  end

  public_api AshJido.Notifier do
    @function load: 2
  end

  public_api AshJido.Persistence.Adapter do
  end

  public_api AshJido.Persistence.StoreInfo do
    @spec store?(module()) :: boolean()
    @spec validate(module()) :: :ok | {:error, String.t()}
  end

  public_api AshJido.Publication do
    @struct __spark_metadata__: :optional,
            actions: :optional,
            condition: :optional,
            include: :optional,
            metadata: :optional,
            signal_type: :optional
    @type include_mode() :: :all | :changes_only | :pkey_only | [atom()]
    @type t() :: %AshJido.Publication{
            __spark_metadata__: term(),
            actions: [atom()] | nil,
            condition: (Ash.Notifier.Notification.t() -> boolean()) | nil,
            include: include_mode() | nil,
            metadata: [atom()] | nil,
            signal_type: String.t() | nil
          }
  end

  public_api AshJido.Resource.JidoAction do
    @struct __spark_metadata__: :optional,
            action: :optional,
            action_parameters: :optional,
            ash_action: :optional,
            description: :optional,
            filters: :optional,
            identity: :optional,
            load: :optional,
            loads: :optional,
            module_name: :optional,
            name: :optional,
            pagination: :optional,
            private_inputs: :optional,
            resource: :optional,
            schema_overrides: :optional,
            select: :optional,
            sorts: :optional
    @type t() :: %AshJido.Resource.JidoAction{
            __spark_metadata__: term(),
            action: atom(),
            action_parameters: [atom()] | nil,
            ash_action: atom() | nil,
            description: String.t() | nil,
            filters: [atom()] | nil,
            identity: [atom()] | atom() | false | nil,
            load: nil | term(),
            loads: term(),
            module_name: atom() | nil,
            name: String.t() | nil,
            pagination: keyword() | nil,
            private_inputs: [atom()] | nil,
            resource: module() | nil,
            schema_overrides: map() | nil,
            select: term(),
            sorts: [atom()] | nil
          }
  end

  public_api AshJido.SignalFactory do
    @spec from_notification(Ash.Notifier.Notification.t(), AshJido.Publication.t()) ::
            {:error, reason()} | {:ok, Jido.Signal.t()}
    @type reason() :: term()
  end

  public_api AshJido.State do
    @macro ash: 1
    @macro ash: 2
    @spec decode_authoring_data(term(), Jido.Catalog.source()) :: {:error, term()} | {:ok, term()}
    @spec derive_routes(map()) :: [map()]
    @spec encode_authoring_data(map(), Jido.Catalog.source()) :: {:error, term()} | {:ok, term()}
    @spec endpoint_kinds() :: [atom()]
    @spec endpoints(map()) :: [map()]
    @spec id() :: String.t()
    @spec update(map()) :: struct()
    @spec verify_connection(map(), map()) :: :ok | {:error, term()}
    @spec vsn() :: pos_integer()
  end

  public_api AshJido.State.Update do
    @struct attrs: :required
    @type t() :: %AshJido.State.Update{attrs: map()}
  end

  public_api AshJido.Type do
  end

  public_api AshJido.TypedStruct do
  end

  public_api Mix.Tasks.AshJido.Install do
  end
end
