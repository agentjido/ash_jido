defmodule AshJidoConsumer.Infrastructure.Counter do
  use Ash.Resource,
    domain: AshJidoConsumer.Infrastructure,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "counters"
    repo(AshJidoConsumer.Repo)
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false
    attribute :count, :integer, allow_nil?: false, default: 0

    attribute :state, :atom,
      constraints: [one_of: [:open, :closed]],
      default: :open,
      allow_nil?: false

    attribute :lock_version, :integer, allow_nil?: false, default: 1
  end

  actions do
    defaults [:read, create: [:id]]

    update :record do
      primary? true
      accept [:count, :state]
      require_atomic? false
      change optimistic_lock(:lock_version)
    end
  end

  policies do
    policy action_type([:read, :create]) do
      authorize_if always()
    end

    policy action_type(:update) do
      authorize_if expr(state == :open)
    end
  end
end
