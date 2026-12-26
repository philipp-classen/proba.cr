# Proba without `spec`: `check` raises `Proba::Failed` when a property fails.
#
#     crystal run examples/bug_hunt.cr
require "../src/proba"

# Returns the middle of *low* and *high*.
def midpoint(low : Int32, high : Int32) : Int32
  (low + high) // 2
end

begin
  Proba.check low: 0.., high: low.. do
    low <= midpoint(low, high) <= high
  end
rescue error : Proba::Failed
  abort error.message
end
