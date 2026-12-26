require "./spec_helper"

# Constants, because a block that uses a local variable runs on one thread.
private CALLS       = Atomic(Int32).new(0)
private FAILED_ONCE = Atomic(Bool).new(false)

private abstract struct Command
end

private record Push < Command, value : Int32

private record Pop < Command

private record Clear < Command

private def explode
  raise "boom"
end

# An error with the frames of two clones of this library in `~/src`: one has
# the default name `proba.cr`, and one has the name `proba`. Only the third
# frame is a file of the library.
private class Cloned < Exception
  def backtrace : Array(String)
    ["/home/me/src/proba.cr/spec/gen_spec.cr:9:3 in '->'",
     "/home/me/src/proba/spec/gen_spec.cr:5:1 in 'helper'",
     "/home/me/src/proba.cr/src/proba/check.cr:139:7 in 'run'",
     "/home/me/src/proba.cr/spec/gen_spec.cr:8:1 in '__crystal_main'"]
  end
end

# Returns false after an expectation that passes.
private def passes_and_returns_false(n : Int32) : Bool
  (n != n).should be_false
end

private def covers_five(n : Int32) : Nil
  cover n == 5
end

describe Proba do
  describe "check" do
    it "passes if the block is true for each test case" do
      check(n: Int32) { n == n }
    end

    it "passes if the block returns a value that is not false" do
      check(n: Int32) { nil }
      check(n: Int32) { n }
    end

    it "fails if the block returns false, and shows how the block ends" do
      report(n: Int32) { n < 0 }.should contain("The block returned false. It ends with `n < 0`.")
      report(n: Int32) { passes_and_returns_false(n) }
        .should contain("The block returned false. It ends with `passes_and_returns_false(n)`.")
    end

    it "shows the first line of a last expression that has more lines" do
      message = report(list: Array(Int32)) do
        list.sum(0_i64)
        list.all? do |element|
          element < 5
        end
      end
      message.should contain("The block returned false. It ends with `list.all? do |element| ...`.")
    end

    it "fails if an expectation fails" do
      message = report(n: UInt8) { n.should be < 200 }
      message.should contain("n = 200")
      message.should contain("Expected 200 to be LessThan 200")
    end

    it "reports the line of the failed expectation" do
      error = expect_raises(Spec::AssertionFailed) do
        check n: Int32 do
          n.should eq(n &+ 1)
        end
      end
      error.line.should eq(__LINE__ - 3)
      error.file.should eq(__FILE__)
    end

    it "reports the line of the check if the block returns false" do
      error = expect_raises(Spec::AssertionFailed) { check(n: Int32) { n != n } }
      error.line.should eq(__LINE__ - 1)
      error.file.should eq(__FILE__)
    end

    it "fails if the block raises an error" do
      message = report(n: Int32) { n.abs }
      message.should contain("n = -2147483648")
      message.should contain("Arithmetic overflow (OverflowError)")
    end

    it "shows where the error comes from, without the frames of the library" do
      message = report(n: Int32) { explode if n > 5 }
      # Crystal 1.22.0 does not find the file of each frame, and prints "??".
      message.should match(/boom \(Exception\)\n  from \S+ in 'explode'/)
      message.should_not match(%r{src/proba/\w+\.cr})
    end

    it "shows a frame that has the directory of the library only as a part of its path" do
      message = report(n: Int32) { raise Cloned.new("boom") }
      message.should end_with("boom (Cloned)\n  from /home/me/src/proba.cr/spec/gen_spec.cr:9:3 in '->'" \
                              "\n  from /home/me/src/proba/spec/gen_spec.cr:5:1 in 'helper'")
    end

    it "does not fail for the value of an expectation" do
      check(flag: Bool) { (flag && !flag).should be_false }
      check flag: Bool do
        (flag && !flag).should be_false if flag
      end
    end

    it "fails for a false value after an expectation" do
      message = report(n: UInt8) do
        n.should be >= 0
        n < 10
      end
      message.should contain("n = 10")
    end

    it "names each value in the report" do
      message = report(a: Array(Int32), b: Array(Int32)) { (a + b).reverse == a.reverse + b.reverse }
      message.should match(/\AFalsified at test \d+ \(PROBA_SEED=#{Proba.seed}\):\n\n  a = \[0\]\n  b = \[1\]\n\nThe block returned false\. It ends with `.+`\.\z/)
    end

    it "takes a pattern that uses the values before it" do
      check list: Gen.array(Int32, size: 1..), index: 0...list.size, pair: {0..index, index...list.size} do
        (0...list.size).should contain(index)
        pair[0].should be <= index
        pair[1].should be >= index
      end
    end

    it "does not change a variable that has the name of a value" do
      n = "outside"
      check(n: Int32) { n.is_a?(Int32) }
      n.should eq("outside")
    end

    it "takes a value that has the name of a parameter of the macro" do
      check values: Array(Int8), description: String, block: Bool do
        values.is_a?(Array(Int8)) && description.is_a?(String) && block.is_a?(Bool)
      end
    end

    it "takes a union of types" do
      classes = Set(String).new
      check(value: Int32 | String | Nil, tests: 300) { classes << value.class.name }
      classes.should eq(Set{"Int32", "String", "Nil"})
    end

    it "takes only the given types of a union, also if they have a parent with more subtypes" do
      commands = [] of Command
      check(command: Push | Pop, tests: 300) { commands << command }
      commands.map(&.class).uniq!.sort_by!(&.name).should eq([Pop, Push])
    end

    it "runs the given number of tests" do
      calls = 0
      check(n: Int32, tests: 37) { calls += 1 }
      calls.should eq(37)
      check(n: Int32, tests: 0) { raise "not called" }
    end

    it "takes a number of tests that does not fit in 32 bits" do
      report(n: Int32, tests: 3_000_000_000) { n < 0 }.should contain("n = 0")
    end

    it "gives seeds that differ by 2 different test cases" do
      first, second = {1000_u64, 1002_u64}.map do |seed|
        values = [] of UInt64
        with_seed(seed) { check(n: UInt64, tests: 20) { values << n } }
        values
      end
      (first & second).reject { |value| value < 3 || value > UInt64::MAX - 3 }.should be_empty
    end

    it "runs `Proba.tests` tests by default" do
      calls = 0
      check(n: Int32) { calls += 1 }
      calls.should eq(Proba.tests)
    end

    it "needs no values" do
      calls = 0
      check { calls += 1 }
      calls.should eq(Proba.tests)
      report { false }.should match(/\AFalsified at test 1 \(PROBA_SEED=\d+\):\n\nThe block returned false\. It ends with `false`\.\z/)
    end

    it "reports an error of a generator" do
      message = report(n: Gen.for(0..9).map { |digit| 10 // digit }) { n >= 0 }
      message.should contain("Division by 0 (DivisionByZeroError)")
    end

    it "generates the same values for the same seed" do
      runs = Array.new(2) do
        values = [] of {Array(String), Float64}
        with_seed(42) { check(a: Array(String), b: Float64) { values << {a, b} } }
        values
      end
      runs[0].map(&.to_s).should eq(runs[1].map(&.to_s))
      runs[0].map(&.to_s).uniq!.size.should be > 50
    end

    it "generates the same first values if there are more tests" do
      few = [] of String
      many = [] of String
      check(text: String, tests: 20) { few << text }
      check(text: String, tests: 50) { many << text }
      many.first(20).should eq(few)
    end

    it "generates small and large values" do
      sizes = [] of Int32
      check(list: Array(Int32), tests: 20) { sizes << list.size }
      sizes.min.should be < 3
      sizes.max.should be > 10
    end
  end

  describe "check with a description" do
    check "is an example of its own", list: Array(Int32), index: 0...list.size do
      list.rotate(index).rotate(-index).should eq(list)
    end

    check "takes the options", n: Int32, tests: 10, threads: 1 do
      n == n
    end

    check "takes a value that has the name of a parameter of the macro", values: Array(Int8), description: String do
      values.is_a?(Array(Int8)) && description.is_a?(String)
    end
  end

  describe "assume" do
    it "discards the test cases that do not fit" do
      calls = 0
      check n: Int32 do
        assume n.even?
        calls += 1
        n.even?.should be_true
      end
      calls.should eq(Proba.tests)
    end

    it "makes the check give up if no test case fits" do
      message = report(n: Int32) { assume n != n }
      message.should match(/\AGave up at test 1 \(PROBA_SEED=\d+\): 1000 test cases in sequence were discarded\. The last reason: `assume` rejected the test case\.\z/)
    end

    it "accepts a condition that holds only for large values" do
      check list: Array(Int32) do
        assume list.size >= 10
        list.size.should be >= 10
      end
    end
  end

  describe "cover" do
    it "passes if each condition holds in a test case" do
      check n: Int32 do
        cover n > 0
        cover n < 0
      end
    end

    it "fails if a condition holds in no test case, also if each test case passes" do
      error = expect_raises(Spec::AssertionFailed) do
        check n: UInt8 do
          cover n >= 0
          cover n > 1000
          cover n.to_s.empty?
        end
      end
      error.message.should eq("Not covered in #{Proba.tests} tests (PROBA_SEED=#{Proba.seed}):\n\n  n > 1000\n  n.to_s.empty?")
      error.line.should eq(__LINE__ - 7)
    end

    it "reports a test case that fails, and not a condition that holds in no test case" do
      message = report(n: Int32) do
        cover n != n
        n < 5
      end
      message.should start_with("Falsified at test")
      message.should_not contain("Not covered")
    end

    it "does not count a test case that `assume` discards" do
      message = report(n: 0..9) do
        cover n == 5
        cover n == 6
        assume n != 5
      end
      message.should eq("Not covered in 1000 tests (PROBA_SEED=#{Proba.seed}):\n\n  n == 5")
    end

    it "takes a condition that has a block, and shows each line of it" do
      check list: Array(Int8) do
        cover list.any? { |element| element > 0 }
      end
      message = report(list: Array(Int8)) do
        # In parentheses, the `do` block belongs to `any?`.
        cover(list.any? do |element|
          element > 1000
        end)
      end
      message.should end_with("\n\n  list.any? do |element|\n    element > 1000\n  end")
    end

    it "counts a condition in a method that the block calls" do
      check(n: 0..9) { covers_five(n) }
      report(n: 0..4) { covers_five(n) }.should end_with("\n\n  n == 5")
    end

    it "counts a test case that only one of many threads runs" do
      # With this seed, the condition holds for the first time at test 152297.
      with_seed(8) do
        check n: UInt64, tests: 300_000 do
          cover n % 1_000_000 == 123_456
          x = n
          500.times { x = x &* 6364136223846793005_u64 &+ 1442695040888963407_u64 }
          x != 0 || n != 0
        end
      end
    end

    it "counts for the inner check, if a check runs in the block of a check" do
      check outer: 0..3, tests: 20 do
        cover outer == 3
        check(inner: 0..9) { cover inner == 7 }
      end
      report(outer: 0..3, tests: 20) { check(inner: 0..9) { cover inner > 9 } }.should end_with("\n\n  inner > 9")
    end

    it "does not count the replays of a check that fails in the block of a check" do
      check outer: Bool, tests: 5 do
        report(inner: 0..9) do
          cover inner > 9
          inner < 5
        end
      end
    end

    it "does nothing outside of a check" do
      cover false
    end
  end

  describe "threads" do
    it "runs a block that uses a local variable on the thread of the caller" do
      thread = Thread.current
      values = [] of Int32
      check(n: Int32, tests: 200_000) do
        Thread.current.should be(thread)
        values << n
      end
      values.size.should eq(200_000)
    end

    it "runs each test one time on many threads" do
      CALLS.set(0)
      check n: UInt64, tests: 300_000 do
        CALLS.add(1)
        x = n
        500.times { x = x &* 6364136223846793005_u64 &+ 1442695040888963407_u64 }
        x != 0 || n != 0
      end
      CALLS.get.should eq(300_000)
    end

    it "finds the same failure on one thread and on many threads" do
      reports = {1, Proba.threads}.map do |threads|
        # With this seed, the first failure is at test 152297.
        with_seed(8) do
          expect_raises(Spec::AssertionFailed) do
            check(n: UInt64, tests: 20_000_000, threads: threads) { n % 1_000_000 != 123_456 }
          end.message
        end
      end
      reports[0].should eq(reports[1])
      reports[0].to_s.should match(/\AFalsified at test 152297 \(PROBA_SEED=8\):\n\n  n = \d*123456\n/)
    end

    it "reports a block that fails only one time" do
      FAILED_ONCE.set(false)
      error = expect_raises(Spec::AssertionFailed) do
        check(n: Int32) { FAILED_ONCE.swap(true) }
      end
      error.message.to_s.should match(/\AThe check failed at test 1 \(PROBA_SEED=\d+\), and then passed with the same values\./)
    end
  end
end
