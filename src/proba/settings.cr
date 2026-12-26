module Proba
  # The number of test cases that a `check` runs by default. The environment
  # variable `PROBA_TESTS` sets it. A check that has the option `tests:` does
  # not use it.
  class_property tests : Int64 = ENV.fetch("PROBA_TESTS", "100").to_i64

  # The seed of all checks. It is random, unless the environment variable
  # `PROBA_SEED` sets it. A failure report shows the seed. The same seed
  # generates the same values again.
  class_property seed : UInt64 = ENV["PROBA_SEED"]?.try(&.to_u64) || Random::Secure.rand(UInt32).to_u64

  # The largest number of threads that a `check` uses. The default is the
  # number of CPUs. The environment variable `PROBA_THREADS` sets it.
  class_property threads : Int32 = ENV["PROBA_THREADS"]?.try(&.to_i) || System.cpu_count.to_i
end
