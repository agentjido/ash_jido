import Config

config :ash, default_string_length_count: :codepoints
config :git_hooks, auto_install: false

# Every test uses the same resolver, so async tests never change this env.
config :ash_jido, :actor_resolver, AshJido.Test.ActorResolver

# At startup Jido loads every module of the listed applications to build its
# Catalog, which slows the whole suite. No test reads the discovered Catalog.
config :jido, Jido.Catalog.Discovery, applications: []
