module Proba
  extend self

  # Checks that the block holds for random values.
  #
  # Each named argument draws one value that matches its pattern, and the
  # block uses the value by that name. See `Source#draw` for the patterns. A
  # union of types is also a pattern here: `Int32 | String` is the same as
  # `Gen.one_of(Int32, String)`. A pattern can use the values before it.
  #
  # ```
  # check list: Array(Int32), index: 0...list.size do
  #   list.rotate(index).rotate(-index).should eq(list)
  # end
  # ```
  #
  # The block fails if it raises an error or returns `false`. The value of an
  # expectation at the end of the block does not count: a block that ends
  # with `flag.should be_false` passes. `check` sees only the expectations in
  # the block itself, not those in a method that the block calls. So the
  # report of a block that returned `false` shows the last expression of the
  # block.
  #
  # If the block fails, `check` shrinks the values, and reports the simplest
  # ones that it found. In a spec, the report is a failed example. If not,
  # `check` raises `Failed`.
  #
  # With a description, `check` is a spec example of its own, as if an `it`
  # with that description contained it:
  #
  # ```
  # check "rotates back", list: Array(Int32), index: 0...list.size do
  #   list.rotate(index).rotate(-index).should eq(list)
  # end
  # ```
  #
  # The arguments `tests:` and `threads:` are options: the number of test
  # cases, and the largest number of threads. A block that uses a variable
  # from outside runs on one thread, because the threads would share the
  # variable.
  #
  # Each name is a variable in the block. Thus a keyword of Crystal, such as
  # `in` or `out`, cannot be a name.
  macro check(*__description, tests = nil, threads = nil, **__values, &block)
    # Crystal gives a named argument to the parameter of the same name, also
    # if that parameter is a splat: with a parameter `**values`, the call
    # `check values: Int32, other: Bool` sets `values` to `Int32` and loses
    # `other`. So the two splats have names that no value has.
    {% text = __description.all? { |node| node.is_a?(StringLiteral) || node.is_a?(StringInterpolation) } %}
    {% unless __description.size <= 1 && text && block && block.args.empty? %}
      {% raise "Usage: `check [description,] name: pattern, ... do ... end`. The block takes no parameters." %}
    {% end %}
    {% if __description.size == 1 %}
      # With these lines, `crystal spec file:line` finds the example from
      # each line of its block.
      {% first = __description[0] %}
      it({{ first }}, {{ first.filename }}, {{ first.line_number }}, {{ block.end_line_number }}) do
        ::Proba.check({% unless __values.empty? %} {{ __values.double_splat }}, {% end %}
          tests: {{ tests }}, threads: {{ threads }}) {{ block }}
      end
    {% else %}
      {% patterns = [] of ASTNode %}
      {% names = [] of StringLiteral %}
      # The patterns that do not use a value before them. They are evaluated
      # one time, outside the block, and the block gets them as an argument.
      # Thus a generator is not built again for each test case, and a pattern
      # that reads a local variable does not make the block a closure.
      {% fixed = [] of ASTNode %}
      # For each value, the index of its pattern in `fixed`, or nil.
      {% slots = [] of ASTNode %}
      {% for name, pattern in __values %}
        # In an argument, `A | B | C` is two calls of `Class#|`, which return
        # a union type. Crystal merges a union of types that have a common
        # parent into the parent, and the parent can have more subtypes. So
        # each type becomes a pattern of `Gen.one_of`.
        {% types = [] of ASTNode %}
        # A macro cannot run `while`. Each of the calls adds a `|` to the
        # text of the pattern, so the text gives enough iterations.
        {% pattern.stringify.split("|").each do
             if pattern.is_a?(Call) && pattern.name == "|"
               types.unshift(pattern.args[0])
               pattern = pattern.receiver
             end
           end %}
        {% unless types.empty? %}
          {% pattern = "::Proba::Gen.one_of(#{pattern}, #{types.splat})".id %}
        {% end %}
        # A pattern can use an earlier value only if it contains the name of
        # that value as a word. A pattern that contains the word for another
        # reason is evaluated for each test case, which is slower but correct.
        {% words = pattern.stringify.gsub(/\W+/, " ").split(" ") %}
        {% if names.any? { |other| words.includes?(other) } %}
          {% slots << nil %}
        {% else %}
          {% slots << fixed.size %}
          {% fixed << pattern %}
        {% end %}
        {% patterns << pattern %}
        {% names << name.stringify %}
      {% end %}
      {% last = block.body.is_a?(Expressions) ? block.body.expressions.last : block.body %}
      # The report of a block that returns false shows the first line of its
      # last expression.
      {% lines = last.stringify.lines %}
      {% ending = lines.size > 1 ? lines[0] + " ..." : lines[0] || "" %}
      ::Proba.run(::Tuple.new({{ fixed.splat }}), {{ tests }}, {{ threads }}, {{ ending }}) do |%source, %fixed|
        %source.holds? do
        {% for name, index in names %}
          {% if slots[index] == nil %}
            %source.draw({{ patterns[index] }}, {{ name }}) do |{{ name.id }}|
          {% else %}
            %source.draw(%fixed[{{ slots[index] }}], {{ name }}) do |{{ name.id }}|
          {% end %}
        {% end %}
        {{ block.body }}
        # `should` returns its receiver, so `flag.should be_false` is false.
        # The text of a method that the block calls is not available here.
        {% if last.stringify =~ /\.should(_not)?\b/ %}
          nil
        {% end %}
        {% for name in names %}
          end
        {% end %}
        end
      end
    {% end %}
  end

  # :nodoc:
  #
  # The `check` macro calls this method. *fixed* holds the patterns that the
  # macro evaluated outside the block. *ending* is the first line of the last
  # expression of the block.
  def self.run(fixed : P, tests : Int?, threads : Int32?, ending : String, file : String = __FILE__,
               line : Int32 = __LINE__, &property : Source, P -> Bool) : Nil forall P
    # A block that captures a variable would share it between threads.
    threads = 1 if property.closure?
    runner = Runner.new((tests || Proba.tests).to_i64, threads || Proba.threads, Proba.seed, ending, file, line) do |source|
      property.call(source, fixed)
    end
    runner.run
  end

  # Discards the current test case unless *condition* is truthy. Use it in a
  # `check` block for values that the property does not apply to.
  def assume(condition) : Nil
    raise Discard.new("`assume` rejected the test case.") unless condition
  end

  # Fails the check if *condition* is truthy in none of its test cases, also
  # if each test case passes. A discarded test case does not count.
  #
  # A check that passes says nothing about a case that its values never
  # have. Use `cover` for a case that the code handles in a different way:
  #
  # ```
  # check "finds what a full search finds", sorted: Gen.array(Int8).map(&.sort), target: Int8 do
  #   cover sorted.includes?(target)
  #   sorted.bsearch { |element| element >= target }.should eq(sorted.find { |element| element >= target })
  # end
  # ```
  #
  # The seed is random, so a rare condition makes the check fail in some
  # runs: a condition that holds in 1 of 50 test cases is missing from 100
  # test cases in 1 of 8 runs. Give such a check more test cases with
  # `tests:`, or a generator that makes the case more frequently.
  #
  # `cover` also counts in a method that the block calls. It cannot fail the
  # check if no test case comes to it, so do not put it in a branch that can
  # stay unused. Outside of a `check` block, and in a fiber that the block
  # starts, it does nothing.
  #
  # Write the block of a condition with `{ }`. A `do` block is a compile
  # error, because Crystal gives it to `cover` and not to the condition.
  macro cover(condition, &block)
    # A macro ignores a block that it does not use. Without this check,
    # `cover list.any? do ... end` compiles, and covers only `list.any?`.
    {% if block %}
      {% raise "The `do` block belongs to `cover`, not to its condition. " \
               "Write the block of the condition with `{ }`." %}
    {% end %}
    ::Proba.covered({{ condition.stringify }}, {{ condition }})
  end

  # :nodoc:
  #
  # The `cover` macro calls this method. *condition* is the text of the
  # condition, and *held* is its value in the current test case.
  def self.covered(condition : String, held) : Nil
    ::Fiber.current.proba_source.try &.cover(condition, !!held)
  end
end
