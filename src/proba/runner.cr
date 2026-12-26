require "wait_group"

module Proba
  # Reports a failed check when the `spec` library is not loaded. The message
  # is the failure report. The cause is the error that the block raised, if
  # any.
  class Failed < Exception
  end

  # The threads that run the test cases of a long check. The context starts a
  # thread only when a fiber needs one, so a program without a long check
  # gets no additional thread.
  private THREADS = Fiber::ExecutionContext::Parallel.new("proba", System.cpu_count.to_i)

  # Runs the test cases of one check.
  #
  # A test case depends only on the seed and on its index, and the runner
  # reports the failure with the lowest index. Thus the result of a check
  # does not depend on the number of threads.
  private class Runner
    # The number of parts into which each worker divides its share of a round.
    # More parts balance the workers better. Fewer parts write to the shared
    # counter less frequently.
    PARTS = 8

    # The block returns false if the property does not hold for the test case
    # of the given source. *ending* is the first line of the last expression
    # of the block of the check, for the report.
    def initialize(@tests : Int64, @threads : Int32, @seed : UInt64, @ending : String,
                   @file : String, @line : Int32, &@property : Source -> Bool)
      @sources = [Source.new]
      # The index of the next test that no worker has taken.
      @next = Atomic(Int64).new(0)
      # The lowest index of a test that did not pass, or `@tests`.
      @failed = Atomic(Int64).new(@tests)
      # The time in nanoseconds that the workers ran in the current round, and
      # the number of choices that their tests made.
      @busy = Atomic(Int64).new(0)
      @choices = Atomic(Int64).new(0)
    end

    # Raises the report of the first test case that does not pass. If each
    # test case passes, raises the report of the conditions of `Proba.cover`
    # that held in none of them.
    def run : Nil
      scale = Scale.new(@threads)
      start = 0_i64
      while start < @tests && @failed.get == @tests
        # Each round has two times the tests of the round before. Thus a short
        # check ends before a thread starts, and a long check has few rounds.
        stop = Math.min(start * 2 + 1, @tests)
        busy, choices = round(start, stop, scale.workers)
        scale.adapt(stop - start, busy, choices)
        start = stop
      end
      # The report runs the block again. These replays must not count for
      # `Proba.cover`, also not for a check that contains this check.
      raise bind(nil) { report(@failed.get) } if @failed.get < @tests
      missed = @sources.flat_map(&.covered.keys).uniq!.reject { |condition| @sources.any?(&.covered[condition]?) }
      return if missed.empty?
      # The text of a condition has more than one line if its block has.
      conditions = missed.join('\n') { |condition| "  #{condition.gsub('\n', "\n  ")}" }
      raise failure("Not covered in #{@tests} tests (PROBA_SEED=#{@seed}):\n\n#{conditions}", nil)
    end

    # Runs the tests from *start* up to, but not including, *stop*. Returns
    # the total time that the workers ran, and the number of choices that
    # their tests made.
    private def round(start : Int64, stop : Int64, workers : Int32) : {Time::Span, Int64}
      @next.set(start)
      @busy.set(0)
      @choices.set(0)
      if workers == 1
        work(@sources[0], stop, stop - start)
      else
        (@sources.size...workers).each { @sources << Source.new }
        part = Math.max(1_i64, (stop - start) // (workers * PARTS))
        group = WaitGroup.new(workers)
        workers.times do |worker|
          THREADS.spawn do
            work(@sources[worker], stop, part)
          ensure
            group.done
          end
        end
        # Without this call, the context starts its threads one by one, with a
        # delay of up to 100 ms for each.
        THREADS.scale_up(workers)
        group.wait
      end
      {@busy.get.nanoseconds, @choices.get}
    end

    # Takes *part* tests at a time, until no test before *stop* is left, or
    # until a test does not pass.
    private def work(source : Source, stop : Int64, part : Int64) : Nil
      choices = 0_i64
      elapsed = Time.measure do
        bind(source) do
          loop do
            first = @next.add(part)
            # A test after a failed one cannot change the result.
            break if first >= Math.min(stop, @failed.get)
            (first...Math.min(first + part, stop)).each do |index|
              passed = passes?(source, index)
              choices += source.count
              next if passed
              @failed.min(index)
              break
            end
          end
        end
      end
      @busy.add(elapsed.total_nanoseconds.to_i64)
      @choices.add(choices)
    end

    # Runs the block with *source* as the source of this fiber. `Proba.cover`
    # then counts for *source*, or for no check if *source* is nil.
    private def bind(source : Source?, &)
      fiber = Fiber.current
      # A check can run in the block of another check, on the same fiber. The
      # source of the outer check comes back when the inner check ends.
      outer, fiber.proba_source = fiber.proba_source, source
      begin
        yield
      ensure
        fiber.proba_source = outer
      end
    end

    private def passes?(source : Source, index : Int64) : Bool
      source.attempt(@seed, index) { falsify(source) }.nil?
    rescue Discard
      # `attempt` gave up. `report` runs the test again and says why.
      false
    end

    # Runs the property on the test case of *source*. Returns the
    # counterexample if the property fails.
    private def falsify(source : Source) : Counterexample?
      Counterexample.new(source, nil) unless @property.call(source)
    rescue error : Discard
      raise error
    rescue error
      Counterexample.new(source, error)
    end

    # Runs test *index* again, shrinks it, and returns the exception that
    # reports it.
    private def report(index : Int64) : Exception
      test = "test #{index + 1} (PROBA_SEED=#{@seed})"
      source = Source.new(record: true)
      begin
        counterexample = source.attempt(@seed, index) { falsify(source) }
      rescue error : Discard
        return failure("Gave up at #{test}: #{error.message}", nil)
      end
      unless counterexample
        return failure("The check failed at #{test}, and then passed with the same values. " \
                       "The block depends on more than its values.", nil)
      end
      minimal = Shrinker.new(counterexample) do |replay|
        falsify(replay)
      rescue Discard
        nil
      end.run
      # The choices fully determine the values, so a replay draws them again.
      replay = Source.new(minimal.source.choices, notes: true)
      begin
        falsify(replay)
      rescue Discard
      end
      values = replay.notes.try(&.join('\n') { |note| "  #{note}" })
      message = ["Falsified at #{test}:", values, reason(minimal.error)].compact.reject(&.empty?).join("\n\n")
      failure(message, minimal.error)
    end

    # Says why the property failed. *error* is what the property raised, if
    # anything.
    private def reason(error : Exception?) : String
      # A last expression can be false for a reason that is not the
      # property: `set.add?(x)`, or a method that ends with `flag.should
      # be_false`. The report shows the expression, so the reader sees this.
      return "The block returned false. It ends with `#{@ending}`." unless error
      # The compiler evaluates this condition when it compiles the method
      # body, which is after all `require`s. Thus `spec` can be required before
      # or after this library.
      {% if @top_level.has_constant?("Spec") %}
        # The message of an expectation is complete without its class.
        return error.message.to_s if error.is_a?(Spec::AssertionFailed)
      {% end %}
      # The frames from this library on are the same for each failure. The
      # pattern ends with a file name, because the directory alone is also in
      # the path of each spec file of a clone of this library at `~/src/proba`.
      frames = error.backtrace.take_while { |frame| frame !~ %r{src/proba/\w+\.cr:} }
      "#{error.message} (#{error.class})#{frames.join { |frame| "\n  from #{frame}" }}"
    end

    # Returns the exception that reports a failed check. *error* is what the
    # property raised, if anything.
    private def failure(message : String, error : Exception?) : Exception
      {% if @top_level.has_constant?("Spec") %}
        if error.is_a?(Spec::AssertionFailed)
          # The spec then shows the expectation that failed, not the `check` call.
          Spec::AssertionFailed.new(message, error.file, error.line)
        else
          Spec::AssertionFailed.new(message, @file, @line)
        end
      {% else %}
        Failed.new(message, cause: error)
      {% end %}
    end
  end
end
