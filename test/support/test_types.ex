defmodule AshJido.Test.Status do
  @moduledoc false
  use Ash.Type.Enum, values: [:open, :closed]
end

defmodule AshJido.Test.ShortName do
  @moduledoc false
  use Ash.Type.NewType, subtype_of: :string, constraints: [min_length: 2, max_length: 8]
end

defmodule AshJido.Test.Address do
  @moduledoc false
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute(:street, :string, allow_nil?: false, public?: true)
    attribute(:secret, :string, sensitive?: true, public?: true)
    attribute(:internal, :string)
  end
end

defmodule AshJido.Test.PatternStruct do
  @moduledoc false
  use Ash.TypedStruct

  typed_struct do
    field(:name, :string, allow_nil?: false, constraints: [match: ~r/^a+$/i])
  end
end

defmodule AshJido.Test.UnsupportedFieldStruct do
  @moduledoc false
  use Ash.TypedStruct

  typed_struct do
    field(:email, :ci_string, allow_nil?: false)
  end
end
