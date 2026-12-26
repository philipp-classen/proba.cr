# `shard.yml` gives the same limit, but the compiler does not read that
# file. Without this check, Crystal 1.18.2 stops in `for.cr` with "undefined
# macro method 'TypeNode#all_methods'". Keep the version equal to `crystal`
# in `shard.yml`.
{% if compare_versions(Crystal::VERSION, "1.22.0") < 0 %}
  {% raise "Proba needs Crystal 1.22.0 or later. This is Crystal #{Crystal::VERSION.id}." %}
{% end %}

require "./proba/*"

# Property-based testing. `check` runs a block on many random values. If the
# block fails, `check` reports the simplest values that make it fail.
#
# ```
# require "proba"
#
# Proba.check a: Array(Int32), b: Array(Int32) do
#   (a + b).size == a.size + b.size
# end
# ```
module Proba
  VERSION = {{ `shards version "#{__DIR__}"`.chomp.stringify }}
end
