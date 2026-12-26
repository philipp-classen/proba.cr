require "spec"
require "../src/proba"

include Proba

# Returns the report of a check that must fail.
#
# The splat has a name that no value has. `Proba.check` gives the reason.
macro report(tests = 1000, **__values, &block)
  expect_raises(Spec::AssertionFailed) do
    check({{ __values.double_splat }}{% unless __values.empty? %},{% end %} tests: {{ tests }}) {{ block }}
  end.message.to_s
end

# Runs the block with the given seed for all checks.
def with_seed(seed : UInt64, &)
  previous = Proba.seed
  Proba.seed = seed
  begin
    yield
  ensure
    Proba.seed = previous
  end
end
