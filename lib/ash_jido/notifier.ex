defmodule AshJido.Notifier do
  @moduledoc """
  Ash notifier that publishes Jido signals when configured resource actions complete.

  AshJido attaches this notifier to any resource that declares a publication:

      use Ash.Resource,
        extensions: [AshJido]

      jido do
        signal_bus MyApp.SignalBus
        publish :create, "my_app.resource.created"
      end
  """

  use Ash.Notifier

  require Logger

  @impl Ash.Notifier
  def notify(%Ash.Notifier.Notification{} = notification) do
    resource = notification.resource
    action_name = notification.action.name

    with {:ok, publications} <- matching_publications(resource, action_name),
         {:ok, bus} <- signal_bus(resource) do
      signals =
        publications
        |> Enum.filter(&passes_condition?(&1, notification))
        |> Enum.flat_map(fn publication ->
          case AshJido.SignalFactory.from_notification(notification, publication) do
            {:ok, signal} ->
              [signal]

            {:error, reason} ->
              Logger.warning(
                "AshJido.Notifier failed to build signal for #{inspect(resource)}.#{action_name}: #{inspect(reason)}"
              )

              []
          end
        end)

      dispatch_signals(bus, signals, resource, action_name)
    else
      {:error, :no_publications} ->
        :ok

      {:error, :no_signal_bus} ->
        Logger.warning(
          "AshJido.Notifier has no signal bus configured for #{inspect(resource)}. " <>
            "Set `signal_bus` in the `jido` DSL block or `config :ash_jido, :signal_bus`."
        )

        :ok

      {:error, {:invalid_signal_bus_mfa, mfa, reason}} ->
        Logger.error("AshJido.Notifier failed resolving signal bus MFA #{inspect(mfa)}: #{inspect(reason)}")

        :ok
    end
  end

  @impl Ash.Notifier
  def requires_original_data?(resource, action) do
    case publications(resource) do
      {:ok, publications} ->
        publications
        |> Enum.filter(&(action.name in (&1.actions || [])))
        |> Enum.any?(&requires_original_data_for_publication?/1)

      _ ->
        false
    end
  end

  defp requires_original_data_for_publication?(publication) do
    :previous_state in List.wrap(publication.metadata)
  end

  defp matching_publications(resource, action_name) do
    case publications(resource) do
      {:ok, publications} ->
        publications
        |> Enum.filter(&(action_name in (&1.actions || [])))
        |> case do
          [] -> {:error, :no_publications}
          matched -> {:ok, matched}
        end

      _ ->
        {:error, :no_publications}
    end
  end

  defp signal_bus(resource) do
    case Spark.Dsl.Extension.fetch_opt(resource, [:jido], :signal_bus) do
      {:ok, configured_bus} ->
        resolve_bus(configured_bus)

      _ ->
        Application.get_env(:ash_jido, :signal_bus)
        |> resolve_bus()
    end
  end

  # Read Spark data directly. AshJido.Info depends on the AshJido extension at
  # compile time, and the extension attaches this notifier, so calling Info here
  # would create a compile-connected cycle.
  defp publications(resource), do: Spark.Dsl.Extension.fetch_persisted(resource, :jido_publications)

  defp resolve_bus(nil), do: {:error, :no_signal_bus}

  defp resolve_bus({module, function, args} = mfa)
       when is_atom(module) and is_atom(function) and is_list(args) do
    try do
      case apply(module, function, args) do
        nil -> {:error, :no_signal_bus}
        bus -> {:ok, bus}
      end
    rescue
      error -> {:error, {:invalid_signal_bus_mfa, mfa, error}}
    end
  end

  defp resolve_bus(bus), do: {:ok, bus}

  defp dispatch_signals(_bus, [], _resource, _action_name), do: :ok

  defp dispatch_signals(bus, signals, resource, action_name) do
    case Jido.Signal.Bus.publish(bus, signals) do
      {:ok, _recorded_signals} ->
        :ok

      {:error, reason} ->
        :telemetry.execute(
          [:ash_jido, :signal, :publication_failed],
          %{count: length(signals)},
          %{resource: resource, action: action_name, reason: inspect(reason)}
        )

        Logger.warning(
          "AshJido.Notifier failed to publish signals for #{inspect(resource)}.#{action_name}: #{inspect(reason)}"
        )
    end

    :ok
  end

  defp passes_condition?(%{condition: nil}, _notification), do: true

  defp passes_condition?(%{condition: condition}, notification) when is_function(condition, 1) do
    try do
      condition.(notification) == true
    rescue
      error ->
        Logger.warning("AshJido.Notifier publication condition raised: #{inspect(error)}")
        false
    end
  end

  defp passes_condition?(_publication, _notification), do: true
end
