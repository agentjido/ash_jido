defmodule AshJido.State do
  @moduledoc """
  Uses an existing Ash resource row as the source of Agent state.

  Import `ash/1` and declare `ash Counter` in the Agent's
  `state` block. This registers the Plugin. Use an unscoped resource with one
  primary key, an integer `:lock_version` attribute, and a primary update
  action with `change optimistic_lock(:lock_version)`. All writers must advance
  `:lock_version`.

  Read the row from `context.plugin_inputs[AshJido.State].runtime.row`.
  Return an `update/1` Directive to propose a write. For durable writes use
  `AshJido.Persistence.Adapter` with both resources on one AshPostgres or
  AshSqlite Repo. The SQLite Repo must enable write transactions.
  Reads and updates use Ash authorization.

  Import `ash/2` and declare `ash Orb, fsm: :state` to bind the final
  `Jido.Plugin.FSM` state to a required atom attribute. Its `:one_of`
  constraint must include every state. Create the row with the initial state
  before the first Turn. Only the FSM can propose changes to this field.
  Updates set `:ash_jido_state` to `true` in the Ash action context so a
  resource policy can reject ordinary updates to the bound field.
  For a Turn in memory, set `context.ash.actor` when the resource requires
  an actor. For durable Turns, use `AshJido.ActorScope.caller_context/2`.
  Recovery repeats the authorized read and checks the original row version.
  """

  use Jido.Plugin

  alias Ash.Resource.Change.OptimisticLock
  alias Ash.Resource.Info
  alias AshJido.Error
  alias Jido.Joi
  alias Spark.Dsl.Extension

  @doc "Declares an Ash resource in an Agent's `state` block."
  defmacro ash(resource, opts \\ []) do
    caller = __CALLER__
    config = Keyword.validate!(opts, [:fsm])

    # Spark imports the state options only inside the state block.
    if Macro.Env.lookup_import(caller, {:initial_state, 1}) == [] do
      raise CompileError,
        file: caller.file,
        line: caller.line,
        description: "declare ash inside the Agent's state block"
    end

    quote do
      Jido.Agent.DSL.register_plugin!(
        {AshJido.State, Map.new([resource: unquote(resource)] ++ unquote(config))},
        __ENV__
      )
    end
  end

  defmodule Update do
    @moduledoc "Proposes one Ash row update in the current Turn."
    use Jido.Agent.Directive
    @enforce_keys [:attrs]
    defstruct [:attrs]

    @type t :: %__MODULE__{attrs: map()}

    @impl true
    def validate(%__MODULE__{attrs: attrs} = directive) when is_map(attrs) and not is_struct(attrs),
      do: {:ok, directive}

    def validate(_directive), do: {:error, :invalid_ash_state_changes}
  end

  @doc "Returns a Directive that proposes attributes for the admitted row."
  @spec update(map()) :: struct()
  def update(attrs) when is_map(attrs) and not is_struct(attrs), do: %Update{attrs: attrs}

  @impl Jido.Agent.Extension
  def lower(dsl, config) do
    if Enum.any?([:schema, :initial_state, :ecto], &match?({:ok, _}, Extension.fetch_opt(dsl, [:__state__], &1))) do
      Jido.Error.validation_result(
        :ash_state_schema_conflict,
        [:state, :ash],
        "ash cannot be combined with schema, initial_state, or ecto"
      )
    else
      {:ok, config}
    end
  end

  @impl Jido.Agent.Extension
  def normalize(%{resource: resource} = config) when is_atom(resource) do
    with [] <- Map.keys(config) -- [:resource, :fsm],
         {:module, ^resource} <- Code.ensure_compiled(resource),
         true <- Info.resource?(resource),
         nil <- Info.multitenancy_strategy(resource),
         [key] when key != :lock_version <- Info.primary_key(resource),
         %{type: Ash.Type.Integer, allow_nil?: false} <- Info.attribute(resource, :lock_version),
         %{manual?: false, changes: changes} <- Info.primary_action(resource, :update),
         true <- Enum.any?(changes, &optimistic_lock?/1) do
      {:ok, config}
    else
      _other -> {:error, :invalid_ash_state_resource}
    end
  end

  def normalize(_config), do: {:error, :invalid_ash_state_resource}

  defp optimistic_lock?(%{change: {OptimisticLock, [attribute: :lock_version]}, where: []}), do: true
  defp optimistic_lock?(_change), do: false

  @impl Jido.Agent.Extension
  def verify(config, definition) do
    if definition.schema == Joi.object(%{}) and definition.initial_state == %{},
      do: verify_binding(config, definition),
      else: {:error, :ash_state_schema_conflict}
  end

  defp verify_binding(%{fsm: field, resource: resource}, definition) do
    with true <- is_atom(field) and field not in Info.primary_key(resource),
         %{data: machine} <- Enum.find(definition.plugins, &(&1.provider == Jido.Plugin.FSM)),
         %{type: Ash.Type.Atom, allow_nil?: false, constraints: constraints} <- Info.attribute(resource, field),
         true <- field in Info.primary_action(resource, :update).accept,
         states = [machine.initial | machine.terminal] ++ Enum.flat_map(machine.transitions, &[&1.from, &1.to]),
         allowed when is_list(allowed) <- constraints[:one_of],
         true <- Enum.all?(states, &(&1 in allowed)) do
      :ok
    else
      _ -> {:error, :invalid_ash_fsm_binding}
    end
  end

  defp verify_binding(_config, _definition), do: :ok

  @impl Jido.Plugin
  def state_spec(_opts), do: {:ash_changes, Joi.map() |> Joi.nullable() |> Joi.default(nil)}

  @impl Jido.Plugin
  def directives(_opts), do: [Update]

  # Carry the routing state to admission without reading the database during preparation.
  @impl Jido.Plugin
  def prepare(input, opts) do
    if opts[:fsm], do: {:ok, input.agent_state.fsm.current}, else: {:ok, nil}
  end

  @impl Jido.Plugin
  def admit(_, %{jido_persistence?: true, caller_context: %{ash: %{actor: actor}}}, _) when not is_nil(actor),
    do: {:error, :invalid_actor_reference}

  def admit(_runtime, admission, opts) do
    with {:ok, actor} <- AshJido.ActorScope.actor(Map.get(admission.caller_context, :ash, %{})) do
      ash_opts = [actor: actor, authorize?: true]
      read_opts = Keyword.put(ash_opts, :not_found_error?, false)

      case Ash.get(Keyword.fetch!(opts, :resource), admission.agent_id, read_opts) do
        {:ok, %{lock_version: version} = row} when is_integer(version) ->
          if opts[:fsm] && Map.fetch!(row, opts[:fsm]) != admission.prepared_input,
            do: {:error, :ash_fsm_state_mismatch},
            else: {:ok, %{row: row, ash_opts: ash_opts}, {:revalidate, version}}

        {:ok, nil} ->
          {:error, :ash_state_not_found}

        {:ok, _row} ->
          {:error, :invalid_ash_state_lock_version}

        {:error, reason} ->
          {:error, Error.from_ash(reason)}
      end
    end
  end

  @impl Jido.Plugin
  def reduce(reduction, _opts) do
    case for(%Update{attrs: attrs} <- reduction.directives, do: attrs) do
      [] -> {:ok, nil}
      [attrs] -> {:ok, attrs}
      _other -> {:error, :multiple_ash_state_updates}
    end
  end

  @impl Jido.Plugin
  def before_commit(_runtime, %{runtime_input: %{row: %resource{} = row, ash_opts: ash_opts}} = commit, opts) do
    field = opts[:fsm]
    attrs = commit.plugin_state || %{}
    protected = [field, :lock_version | Info.primary_key(resource)]

    if Enum.all?(Map.keys(attrs), &(is_atom(&1) and &1 not in protected)) do
      attrs = if field, do: Map.put(attrs, field, commit.candidate_state.fsm.current), else: attrs

      cond do
        map_size(attrs) == 0 ->
          :ok

        commit.jido_persistence? ->
          opts = Keyword.put(ash_opts, :rollback_on_error?, false)
          {:with_checkpoint, {resource, fn -> save(row, attrs, opts, field) end}}

        true ->
          save(row, attrs, ash_opts, field)
      end
    else
      {:error, :invalid_ash_state_changes}
    end
  end

  def before_commit(_runtime, _commit, _opts), do: {:error, :ash_state_not_admitted}

  # A proposal belongs to one Turn. Only the Ash row stores its contents.
  @impl Jido.Plugin
  def dump(_proposal, _context, _opts), do: {:ok, nil}

  @impl Jido.Plugin
  def load(nil, _context, _opts), do: {:ok, nil}

  defp save(row, attrs, opts, field) do
    case Ash.update(row, attrs, Keyword.put(opts, :context, %{ash_jido_state: true})) do
      {:ok, updated} ->
        if updated.lock_version > row.lock_version and (is_nil(field) or Map.fetch!(updated, field) == attrs[field]),
          do: :ok,
          else: {:error, :ash_state_update_mismatch}

      {:error, %Ash.Error.Invalid{} = error} ->
        if Enum.any?(Error.extract_underlying_errors(error), &match?(%Ash.Error.Changes.StaleRecord{}, &1)),
          do: {:error, :stale_ash_state},
          else: {:error, Error.from_ash(error)}

      {:error, %Ash.Error.Forbidden{} = error} ->
        {:error, Error.from_ash(error)}

      {:error, _other} ->
        {:error, :indeterminate}
    end
  catch
    _kind, _reason -> {:error, :indeterminate}
  end
end
