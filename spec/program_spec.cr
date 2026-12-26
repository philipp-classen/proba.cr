require "./spec_helper"

# The programs that the examples below compile, each with a name. Some must
# not compile, and some must run without `spec`, so they cannot be part of
# this spec program.
private PROGRAMS = {
  "positional argument" => "Proba.check(Int32) { true }",
  "block parameter"     => "Proba.check(n: Int32) { |n| true }",
  "no block"            => "Proba.check(n: Int32)",
  "not a pattern"       => "Proba.check(n: 5) { true }",
  "no generator"        => "Proba.check(n: Symbol) { true }",
  "range of Int128"     => "Proba.check(n: 1_i128..2_i128) { true }",
  "Int128"              => "Proba.check(n: Int128) { true }",
  "BigInt"              => "require \"big\"\nProba.check(n: BigInt) { true }",
  "range of BigInt"     => "require \"big\"\nProba.check(n: BigInt.new(1)..BigInt.new(2)) { true }",
  "range of two types"  => "Proba.check(a: UInt8, b: 0..a) { true }",
  "too many choices"    => "Proba.check(list: Proba::Gen.array(Bool, size: 70_000)) { true }",
  "protected new"       => "Proba.check(path: Path) { true }",
  "not a record"        => <<-CRYSTAL,
    class Counter
      getter count = 0
    end

    Proba.check(counter: Array(Counter)) { true }
    CRYSTAL
  "no subtypes" => <<-CRYSTAL,
    abstract struct Shape
    end

    Proba.check(shape: Shape) { true }
    CRYSTAL
  "cover with a do block" => <<-CRYSTAL,
    Proba.check(list: Array(Int32)) do
      Proba.cover list.any? do |element|
        element > 0
      end
    end
    CRYSTAL
  "pattern for no record"   => "Proba::Gen.for(Array(Int32), size: 3)",
  "pattern for no variable" => <<-CRYSTAL,
    record Point, x : Int32, y : Int32

    Proba::Gen.for(Point, z: 0..9)
    CRYSTAL
  "without spec" => <<-CRYSTAL,
    Proba.check(n: Int32) { n == n }
    begin
      Proba.check(n: Int32) { Proba.cover n != n }
    rescue failed : Proba::Failed
      puts failed.message
    end
    begin
      Proba.check(n: Int32) { n < 1000 }
    rescue failed : Proba::Failed
      puts failed.message, failed.cause.inspect
    end
    begin
      Proba.check(n: Int32, tests: 100_000) { 100 // n }
    rescue failed : Proba::Failed
      puts failed.message.to_s.lines.first(5).join('\n'), failed.cause.class
    end
    Proba.check(n: Int32) { n < 0 }
    CRYSTAL
  "spec after proba" => <<-CRYSTAL,
    require "spec"

    it "fails" do
      Proba.check(n: Int32) { n < 1000 }
    end
    CRYSTAL
  "settings" => <<-'CRYSTAL',
    calls = 0
    Proba.check(n: Int32) { calls += 1 }
    puts "tests=#{Proba.tests} calls=#{calls} seed=#{Proba.seed} threads=#{Proba.threads}"
    CRYSTAL
}

# The environment of the program "settings".
private SETTINGS = {"PROBA_TESTS" => "7", "PROBA_SEED" => "42", "PROBA_THREADS" => "3"}

private OUTPUTS = {} of String => String

# Returns the output of the program *name*. The first call compiles all
# programs at the same time, so the examples wait for the compiler only once.
private def output(name : String) : String
  if OUTPUTS.empty?
    results = Channel({String, String}).new
    PROGRAMS.each do |program, source|
      spawn do
        output = IO::Memory.new
        Process.run(ENV.fetch("CRYSTAL", "crystal"), ["eval", %(require "./src/proba"\n#{source})],
          env: program == "settings" ? SETTINGS : nil, chdir: "#{__DIR__}/..", output: output, error: output)
        results.send({program, output.to_s})
      end
    end
    PROGRAMS.size.times do
      program, text = results.receive
      OUTPUTS[program] = text
    end
  end
  OUTPUTS[name]
end

# Each example waits for the compiler, so `crystal spec --tag '~slow'` skips
# them.
describe "A program that uses Proba", tags: "slow" do
  it "does not compile if `check` gets a positional argument, a block parameter or no block" do
    usage = "Error: Usage: `check [description,] name: pattern, ... do ... end`. The block takes no parameters."
    output("positional argument").should contain(usage)
    output("block parameter").should contain(usage)
    output("no block").should contain(usage)
  end

  it "does not compile if a value is not a pattern" do
    output("not a pattern").should contain("Error: Int32 is not a pattern. A pattern is a type, a range, " \
                                           "a `Proba::Gen`, or a tuple or named tuple of patterns.")
  end

  it "does not compile if a type has no generator" do
    output("no generator").should contain("Error: No generator for Symbol. " \
                                          "Define `def Proba::Gen.for(type : Symbol.class)`.")
    output("not a record").should contain("Error: No generator for Counter. " \
                                          "Define `def Proba::Gen.for(type : Counter.class)`.")
    output("range of Int128").should contain("Error: No generator for a range of Int128.")
    output("Int128").should contain("Error: No generator for Int128. Define `def Proba::Gen.for(type : Int128.class)`.")
    output("BigInt").should contain("Error: No generator for BigInt. Define `def Proba::Gen.for(type : BigInt.class)`.")
    output("range of BigInt").should contain("Error: No generator for a range of BigInt.")
    output("range of two types").should contain("Error: No generator for Range(Int32, UInt8). " \
                                                "The two limits of a range must have the same type.")
    output("protected new").should contain("Error: No generator for Path. " \
                                           "Define `def Proba::Gen.for(type : Path.class)`.")
    output("no subtypes").should contain("Error: No generator for Shape, because it has no subtypes.")
  end

  it "does not compile if `Gen.for` gets a pattern that it cannot use" do
    output("pattern for no variable").should contain("Error: Point has no instance variable `z`. It has `x`, `y`.")
    output("pattern for no record").should contain("Error: `Gen.for` takes a pattern for an instance variable only if `new` " \
                                                   "builds the type from its instance variables. Array(Int32) is not such a type.")
  end

  it "does not compile if a `do` block follows `cover`" do
    output("cover with a do block").should contain("Error: The `do` block belongs to `cover`, not to its condition. " \
                                                   "Write the block of the condition with `{ }`.")
  end

  it "gives up at once if a test case makes too many choices" do
    output("too many choices").should match(/Gave up at test 1 \(PROBA_SEED=\d+\): The test case made more than 65536 choices\./)
  end

  it "raises `Proba::Failed` if `spec` is not loaded" do
    text = output("without spec")
    text.should match(/\ANot covered in 100 tests \(PROBA_SEED=\d+\):\n\n  n != n\n/)
    text.should match(/^Falsified at test \d+ \(PROBA_SEED=\d+\):\n\n  n = 1000\n\nThe block returned false\. It ends with `n < 1000`\.\nnil\n/m)
    text.should match(/^Falsified at test \d+ \(PROBA_SEED=\d+\):\n\n  n = 0\n\nDivision by 0 \(DivisionByZeroError\)\n/m)
    text.should contain("\nDivisionByZeroError\n")
    text.should match(/^Unhandled exception: Falsified at test \d+ \(PROBA_SEED=\d+\):\n\n  n = 0\n\n/m)
    text.should contain("The block returned false. It ends with `n < 0`. (Proba::Failed)\n")
  end

  it "fails the example if `spec` is loaded after Proba" do
    text = output("spec after proba")
    text.should match(/Falsified at test \d+ \(PROBA_SEED=\d+\):\n\s+n = 1000\n/)
    text.should contain("1 examples, 1 failures, 0 errors, 0 pending")
  end

  it "takes its settings from the environment" do
    output("settings").should eq("tests=7 calls=7 seed=42 threads=3\n")
  end
end
