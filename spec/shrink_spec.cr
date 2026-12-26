require "./spec_helper"

private record Point, x : Int32, y : Int32

private abstract class Expr
end

private class Num < Expr
  getter value : Int32

  def initialize(@value : Int32)
  end

  def inspect(io : IO) : Nil
    io << value
  end
end

private class Add < Expr
  getter left : Expr
  getter right : Expr

  def initialize(@left : Expr, @right : Expr)
  end

  def inspect(io : IO) : Nil
    io << '(' << left.inspect << " + " << right.inspect << ')'
  end
end

private class Div < Expr
  getter left : Expr
  getter right : Expr

  def initialize(@left : Expr, @right : Expr)
  end

  def inspect(io : IO) : Nil
    io << '(' << left.inspect << " / " << right.inspect << ')'
  end
end

private def evaluate(expr : Expr) : Int64
  case expr
  when Num then expr.value.to_i64
  when Add then evaluate(expr.left) + evaluate(expr.right)
  when Div then evaluate(expr.left) // evaluate(expr.right)
  else          raise "No such expression: #{expr.inspect}"
  end
end

# Returns true if *expr* divides by the number zero. A property that permits
# this case fails only for a divisor that is a longer expression.
private def divides_by_literal_zero?(expr : Expr) : Bool
  case expr
  when Add then divides_by_literal_zero?(expr.left) || divides_by_literal_zero?(expr.right)
  when Div
    expr.right.as?(Num).try(&.value) == 0 || divides_by_literal_zero?(expr.left) || divides_by_literal_zero?(expr.right)
  else false
  end
end

# Returns the lines of the values in the report of a check that must fail.
# A property that fails for few test cases needs more *tests*.
macro shrunk(tests = 1000, **__values, &block)
  report({{ __values.double_splat }}, tests: {{ tests }}) {{ block }}.lines[2..].take_while { |line| !line.empty? }.map(&.strip)
end

describe "The shrinker" do
  it "reduces an integer to the limit of the failure" do
    shrunk(n: Int32) { n < 1000 }.should eq(["n = 1000"])
    shrunk(n: Int32) { n > -1000 }.should eq(["n = -1000"])
    shrunk(n: UInt64) { n < 1_000_000_000_000 }.should eq(["n = 1000000000000"])
    shrunk(n: 50..5000) { n < 70 }.should eq(["n = 70"])
    shrunk(n: -5000..-50) { n > -70 }.should eq(["n = -70"])
  end

  it "prefers a positive integer to a negative one" do
    shrunk(n: Int32) { n.abs < 10 }.should eq(["n = 10"])
  end

  it "reduces a float to its simplest integer part and fraction" do
    shrunk(x: Float64) { !(x >= 1e10) }.should eq(["x = 10000000000.0"])
    shrunk(x: Float64) { x.nan? || x.infinite? || x == x.round }.should eq(["x = 0.5"])
    shrunk(x: Float64) { !(x > 100) || x == x.round }.should eq(["x = 100.5"])
    shrunk(x: Float64) { !(x < 0) || x.infinite? || x == x.round }.should eq(["x = -0.5"])
    shrunk(x: Float32) { x.nan? || x.infinite? || x == x.round }.should eq(["x = 0.5"])
    shrunk(x: Float64) { !(0 < x < 1e-5) }.should eq(["x = 7.62939453125e-6"])
  end

  it "reduces a float to the first one that has no exact successor" do
    shrunk(x: Float64) { x.nan? || x + 1 > x }.should eq(["x = 9.007199254740992e+15"])
  end

  it "finds the special floats" do
    shrunk(x: Float64) { !x.nan? }.should eq(["x = NaN"])
    shrunk(x: Float64) { x.finite? }.should eq(["x = Infinity"])
  end

  it "reduces a string to few and simple characters" do
    shrunk(text: String) { text.size < 5 }.should eq([%(text = "aaaaa")])
    shrunk(text: String, tests: 100_000) { !text.matches?(/a.*x/) }.should eq([%(text = "ax")])
    shrunk(text: String) { text.ascii_only? }.should eq([%(text = "\\u0080")])
    shrunk(char: Char) { !char.ascii_uppercase? }.should eq(["char = 'A'"])
  end

  it "deletes the elements that the failure does not need" do
    shrunk(list: Array(Int32)) { list.all? { |x| x < 900 } }.should eq(["list = [900]"])
    shrunk(list: Array(Int32)) { list.size < 3 }.should eq(["list = [0, 0, 0]"])
    shrunk(bytes: Bytes) { !bytes.includes?(7_u8) }.should eq(["bytes = Bytes[7]"])
  end

  it "reduces the elements of a collection" do
    shrunk(list: Array(Int32)) { list.reverse == list }.should eq(["list = [0, 1]"])
    shrunk(list: Array(Int32)) { list.sort == list }.should eq(["list = [0, -1]"])
    shrunk(list: Array(Int32)) { list.uniq.size == list.size }.should eq(["list = [0, 0]"])
    shrunk(list: Array(Int32)) { list.uniq.size < 3 }.should eq(["list = [0, 1, 2]"])
    shrunk(set: Set(Int32)) { set.size < 4 }.should eq(["set = Set{0, 1, 2, 3}"])
    shrunk(set: Gen.set(0..1000, size: 3..)) { set.sum < 500 }.should eq(["set = Set{0, 1, 499}"])
  end

  it "moves a sum into one element" do
    shrunk(list: Array(Int32)) { list.sum(0_i64) < 1000 }.should eq(["list = [1000]"])
    shrunk(a: 0..100_000, b: 0..100_000) { a + b < 1000 }.should eq(["a = 0", "b = 1000"])
  end

  it "lowers two values that must agree" do
    shrunk(x: Int32, y: Int32, tests: 100_000) { x < 10 || x != y }.should eq(["x = 10", "y = 10"])
    shrunk(x: Int32, y: Int32, tests: 100_000) { x < 10 || !(1 <= x.to_i64 - y <= 4) }.should eq(["x = 10", "y = 6"])
    shrunk(point: Point, tests: 100_000) { point.x != point.y || point.x < 100 }
      .should eq(["point = Point(@x=100, @y=100)"])
  end

  it "lowers a value that needs a large second value" do
    shrunk(a: 0..100_000, b: 0..100_000) { a.to_i64 * b < 1000 }.should eq(["a = 1", "b = 1000"])
    shrunk(low: 0.., high: low..) { low.to_i64 + high <= Int32::MAX }.should eq(["low = 1", "high = 2147483647"])
  end

  it "puts the simpler of two adjacent values first" do
    shrunk(hash: Hash(String, Int32)) { hash.size < 3 }.should eq([%(hash = {"" => 0, "a" => 0, "b" => 0})])
  end

  it "reduces a value that depends on another value" do
    shrunk(list: Array(Int8), index: 0..list.size, length: 0..10) { index + length <= list.size || list.size < 3 }
      .should eq(["list = [0, 0, 0]", "index = 0", "length = 4"])
  end

  it "reduces a collection whose size is an earlier value" do
    shrunk(count: 1..20, list: Gen.array(Int32, size: count), last: Int32) { last < 1000 }
      .should eq(["count = 1", "list = [0]", "last = 1000"])
    shrunk(count: 0..9, text: Gen.string('a'..'z', size: count), n: 0..99) { n < 50 || text.size < 2 }
      .should eq(["count = 2", %(text = "aa"), "n = 50"])
  end

  it "reduces a value of a generator that draws a size and then the contents" do
    grid = Gen.new do |source|
      width = source.draw(1..9)
      Array.new(source.draw(1..9)) { Array.new(width) { source.draw(0..99) } }
    end
    shrunk(grid: grid, n: Int32) { n < 500 }.should eq(["grid = [[0]]", "n = 500"])
    shrunk(grid: grid, n: Int32) { n < 500 || grid.size < 2 || grid[0].size < 3 }
      .should eq(["grid = [[0, 0, 0], [0, 0, 0]]", "n = 500"])
    shrunk(grids: Gen.array(grid, size: 2..4), n: Int32) { n < 500 }.should eq(["grids = [[[0]], [[0]]]", "n = 500"])
    shrunk(pair: {grid, 0..1000}, text: String) { pair[1] < 500 || text.size < 2 }
      .should eq(["pair = {[[0]], 500}", %(text = "aa")])
  end

  it "reduces a shuffled list to the order of the list" do
    shrunk(list: Gen.shuffled((1..9).to_a)) { list.first < 9 }.should eq(["list = [9, 2, 3, 4, 5, 6, 7, 8, 1]"])
    shrunk(list: Gen.shuffled(%w[a b c d])) { false }.should eq([%(list = ["a", "b", "c", "d"])])
  end

  it "replaces a value by a value inside it" do
    shrunk(expr: Expr, tests: 100_000) do
      assume !divides_by_literal_zero?(expr)
      evaluate(expr)
    end.should eq(["expr = (0 / (0 + 0))"])
  end

  it "reduces the values of a generator that maps and filters" do
    shrunk(n: Gen.for(Int32).map { |x| x.to_i64 * 2 }) { n < 1000 }.should eq(["n = 1000"])
    shrunk(n: Gen.for(Int32).select(&.odd?)) { n < 1000 }.should eq(["n = 1001"])
    shrunk(word: Gen.string('a'..'z', size: 3..)) { !word.includes?('q') }.should eq([%(word = "aaq")])
    shrunk(day: Gen.element_of(%w[mon tue wed thu fri])) { day == "mon" || day == "tue" }.should eq([%(day = "wed")])
  end

  it "reduces to the first of the patterns of `one_of`" do
    shrunk(value: Gen.one_of(Nil, Bool, 1..9)) { false }.should eq(["value = nil"])
    shrunk(value: Gen.one_of(Nil, Bool, 1..9)) { value.nil? }.should eq(["value = false"])
    shrunk(value: Gen.one_of(Nil, Bool, 1..9)) { !value.is_a?(Int32) }.should eq(["value = 1"])
  end

  it "reduces a nilable value to nil" do
    shrunk(value: Int32?, other: String?) { value.nil? || other.nil? || value < 3 }.should eq(["value = 3", %(other = "")])
    shrunk(value: Int32?) { false }.should eq(["value = nil"])
  end

  it "stops at once after 5000 replays", tags: "slow" do
    calls = 0
    last = Time.instant
    report(list: Gen.array(Int32, size: 2000), tests: 5) do
      calls += 1
      last = Time.instant
      list.uniq.size < 1000
    end
    # One call finds the failure, one call records its choices, and one call
    # collects the values for the report.
    calls.should eq(5003)
    # Before the shrinker stopped at its limit, it went on for 3 seconds.
    (Time.instant - last).should be < 1.second
  end

  it "reports the values of the last call of the block" do
    seen = [] of Array(Int32)
    message = report(list: Array(Int32)) do
      seen << list
      list.sum(0_i64) < 500
    end
    message.should contain("list = #{seen.last.inspect}\n")
    seen.last.sum.should be >= 500
  end
end
