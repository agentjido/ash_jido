import Config

config :ash, default_string_length_count: :codepoints
config :git_hooks, auto_install: false

# At startup Jido loads every module of the listed applications to build its
# Catalog, which slows the whole suite. No test reads the discovered Catalog.
config :jido, Jido.Catalog.Discovery, applications: []
