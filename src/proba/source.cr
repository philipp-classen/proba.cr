# :nodoc:
class Fiber
  # :nodoc:
  #
  # The source of the check that this fiber runs, if any. `Proba.cover` can
  # be in a method that the block of the check calls, so it finds the check
  # here, and not through an argument.
  property proba_source : Proba::Source?
end

module Proba
  # Rejects the current test case. `check` then makes a new one.
  private class Discard < Exception
  end

  # Makes the choices that determine one test case.
  #
  # A generator takes all its randomness from a source, so the choices alone
  # determine the values of a test case. To shrink a failing test case, the
  # shrinker replays a simpler sequence of choices. For this to work, a
  # generator must map smaller choices to simpler values.
  class Source
    # A test case that makes more choices is discarded. This limit stops a
    # generator that draws values without end.
    private MAX_CHOICES = 1 << 16

    # A test case that made this many choices gets no more optional parts. A
    # type that contains itself in a collection, such as a tree of nodes that
    # have an array of nodes, reaches this limit with a large budget.
    private MANY_CHOICES = MAX_CHOICES // 4

    # The largest budget of a test case. See `budget`.
    private MAX_SIZE = 100

    # `attempt` gives up after this many discarded test cases in sequence.
    private DISCARDS = 1000

    # `array` discards the test case after this many rejected elements in
    # sequence.
    private REJECTS = 100

    # `int` gives each integer of a range the same probability, if the range
    # has at most this many integers. `Int8` and `UInt8` have one more, so
    # each integer type gets its limits frequently.
    private UNIFORM = 255

    # Each worker thread writes to its own source and random number generator
    # for each choice. If two of these objects share a cache line, each write
    # stalls the other thread. The padding keeps their fields apart. Measured
    # with Crystal 1.22.3 on 32 threads: without the padding, a check of
    # `Int32` values takes 1.6 times as long.
    private PADDING = 128

    private class Generator < Random::PCG32
      @padding = StaticArray(UInt8, PADDING).new(0_u8)
    end

    # The choices of the current test case, if the source records them.
    protected getter choices = [] of UInt64

    # The start and end index in `choices` of each drawn value and of each
    # collection element. Inner spans come before the spans that contain them.
    protected getter spans = [] of {Int32, Int32}

    # A line for each value that `check` names, if the source keeps notes.
    protected getter notes : Array(String)?

    # The number of choices that the current test case made.
    protected getter count = 0

    # Each condition of `Proba.cover` that a test case of this source came
    # to, with true if the condition held in one of them. A discarded test
    # case does not count.
    protected getter covered = {} of String => Bool

    # Each change that `cover` made to `covered`: the condition, and the
    # value that it had before. `attempt` takes back the changes of a
    # discarded test case.
    @changes = [] of {String, Bool?}

    @random = Generator.new(0_u64)
    @replay : Array(UInt64)?
    @budget = 0
    @padding = StaticArray(UInt8, PADDING).new(0_u8)

    # Creates a source that makes random choices.
    protected def initialize(@record : Bool = false)
    end

    # Creates a source that makes the choices of *replay* again, and records
    # the result. When *replay* is used up, each further choice is 0.
    protected def initialize(@replay : Array(UInt64), notes : Bool = false)
      @record = true
      @notes = [] of String if notes
    end

    # Runs the block on test case *index* of *seed*. If the block raises
    # `Discard`, runs it again with other choices. Raises `Discard` after
    # `DISCARDS` of them in sequence.
    protected def attempt(seed : UInt64, index : Int, &)
      # `PCG32` adds the seed to two times the index. Without the factor, the
      # seeds 5 and 7 give test 2 and test 1 the same first choice. The factor
      # is 2^64 divided by the golden ratio, which spreads the seeds.
      @random.new_seed(seed &* 0x9E3779B97F4A7C15_u64, index.to_u64)
      # The step 61 has no common factor with `MAX_SIZE`. Thus 100 tests in
      # sequence use each size one time, and a few tests in sequence mix
      # small and large sizes. `Scale` compares the speed of small groups of
      # tests, which is possible only if each group has such a mix.
      size = 1 + (index % MAX_SIZE).to_i * 61 % MAX_SIZE
      discards = 0
      loop do
        @count = 0
        # Some filters accept only large values, so each discard adds budget.
        @budget = Math.min(MAX_SIZE, size + discards)
        # An array that was never filled has a null buffer. To clear it takes
        # about 80 ns with glibc 2.43 on a CPU with AVX-512, which is more
        # than a test case of one integer takes.
        if @record
          @choices.clear
          @spans.clear
        end
        changes = @changes.size
        begin
          return yield
        rescue error : Discard
          # The property was not tested for a discarded test case, so the
          # test case covers nothing.
          while @changes.size > changes
            condition, before = @changes.pop
            before.nil? ? @covered.delete(condition) : (@covered[condition] = before)
          end
          # After `MANY_CHOICES`, a test case gets only required parts. If
          # these fill the rest up to `MAX_CHOICES`, one more attempt is
          # unlikely to stay below the limit.
          raise error if @count == MAX_CHOICES
          discards += 1
          next if discards < DISCARDS
          raise Discard.new("#{DISCARDS} test cases in sequence were discarded. " \
                            "The last reason: #{error.message}")
        end
      end
    end

    # Chooses an integer from 0 to *max*. The block picks the random choice,
    # so it controls the distribution. A replay does not call the block.
    protected def choose(max : UInt64, & : Random -> UInt64) : UInt64
      if @count == MAX_CHOICES
        raise Discard.new("The test case made more than #{MAX_CHOICES} choices.")
      end
      choice = if replay = @replay
                 # A shrunk sequence can supply a choice to a generator with
                 # a smaller *max*.
                 Math.min(replay.fetch(@count, 0_u64), max)
               else
                 yield @random
               end
      @count += 1
      @choices << choice if @record
      choice
    end

    # Chooses an integer from 0 to *max*, each with the same probability.
    protected def choose(max : UInt64) : UInt64
      choose(max, &.rand(0_u64..max))
    end

    # The number of optional parts that the current value can still get: the
    # elements of a collection above its smallest size, and the alternatives
    # other than the first. Each of them takes one unit.
    #
    # A value of a type that contains itself is finite, because its budget
    # becomes empty: each alternative takes one unit, and `array` gives each
    # element of a collection half of the budget of the collection.
    private def budget : Int32
      @count < MANY_CHOICES ? @budget : 0
    end

    # Decides if a collection gets one more element. The collection gets one
    # fifth of the budget as elements on average.
    protected def more? : Bool
      spend(choose(1) { |random| random.rand(budget + 4) < budget ? 1_u64 : 0_u64 }) == 1
    end

    # Chooses one of *count* alternatives. The first alternative must be the
    # simplest, because an empty budget permits only the first.
    protected def pick(count : Int32) : UInt64
      spend(choose(count.to_u64 - 1) { |random| budget > 0 ? random.rand(count).to_u64 : 0_u64 })
    end

    private def spend(choice : UInt64) : UInt64
      @budget -= 1 if choice > 0 && @budget > 0
      choice
    end

    # Records for `Proba.cover` that the current test case came to
    # *condition*, and if the condition held.
    protected def cover(condition : String, held : Bool) : Nil
      before = @covered[condition]?
      # A condition changes at most two times: to false, and then to true.
      # So `@changes` stays short, also in a check of many test cases.
      return if before || before == held
      @changes << {condition, before}
      @covered[condition] = held
    end

    # Records that the choices from *start* on made one value. A value that
    # consists of one other value has the same span. One record is enough
    # for the two, and the shrinker then tries the span one time.
    private def span(start : Int32) : Nil
      return unless @record
      span = {start, @count}
      @spans << span unless start == @count || @spans.last? == span
    end
  end
end
