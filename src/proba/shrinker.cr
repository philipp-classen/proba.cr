module Proba
  # A test case for which the property fails, and the error that the property
  # raised, if any.
  private record Counterexample, source : Source, error : Exception?

  # Reduces a counterexample to a simpler one: a test case with fewer choices,
  # or with as many choices and smaller ones.
  private class Shrinker
    # The shrinker stops after this many replays, or after this time. A large
    # test case needs many replays, and a slow property needs much time for
    # each replay. Without the two limits, a failure report can take minutes.
    MAX_REPLAYS = 5_000
    MAX_TIME    = 10.seconds

    # Ends `run` from inside a pass.
    private class Limit < Exception
    end

    # The block runs the property on the test case of the given source. It
    # returns the counterexample if the property fails again.
    def initialize(@best : Counterexample, &@replay : Source -> Counterexample?)
      @replays = 0
      @deadline = Time.instant + MAX_TIME
      @improved = false
      # The source of the last replay. `realign` reads its spans and its
      # choices.
      @replayed = @best.source
    end

    def run : Counterexample
      loop do
        @improved = false
        # The first three passes remove choices, and each later replay is
        # faster for a shorter test case.
        truncate
        delete_spans
        hoist_spans
        lower_choices
        lower_pairs
        swap_spans
        # One pass can make a change that another pass can continue.
        break unless @improved
      end
      @best
    rescue Limit
      @best
    end

    private def choices : Array(UInt64)
      @best.source.choices
    end

    # Replays *candidate*. Keeps the result if the property fails again and
    # the result is simpler than the best counterexample.
    private def consider(candidate : Array(UInt64)) : Bool
      raise Limit.new if @replays == MAX_REPLAYS || Time.instant >= @deadline
      @replays += 1
      @replayed = Source.new(candidate)
      result = @replay.call(@replayed)
      return false unless result
      # A replay can record other choices than *candidate*: it clamps a choice
      # that is too large, and it adds zeros.
      recorded = result.source.choices
      return false unless {recorded.size, recorded} < {choices.size, choices}
      @best = result
      @improved = true
    end

    # Considers `choices` with the values at some indexes replaced. An earlier
    # step can leave fewer choices than an index.
    private def replace(changes : Hash(Int32, UInt64)) : Bool
      return false unless changes.each_key.all? { |index| index < choices.size }
      candidate = choices.dup
      changes.each { |index, value| candidate[index] = value }
      consider(candidate)
    end

    # Searches 0 to *high* for a small value for which the block is true. The
    # block must be true for *high*.
    private def lower(high : UInt64, & : UInt64 -> Bool) : Nil
      return if high == 0 || yield 0_u64
      low = 0_u64
      while low + 1 < high
        middle = low + (high - low) // 2
        if yield middle
          high = middle
        else
          low = middle
        end
      end
    end

    # Cuts off the end of the choices. The replay continues with zeros, which
    # produce the simplest values.
    private def truncate : Nil
      lower(choices.size.to_u64) { |size| consider(choices.first(size)) }
    end

    # Deletes one drawn value or one collection element at a time.
    private def delete_spans : Nil
      kept = 0
      loop do
        spans = @best.source.spans
        break if kept >= spans.size
        # The outer spans are last. To delete one of them removes all the
        # spans inside it in one replay.
        start, stop = spans[spans.size - 1 - kept]
        kept += 1 unless consider(choices[0...start] + choices[stop..])
      end
    end

    # Replaces a value by one of the values inside it: the expression
    # `(1 + 2) * 3` becomes `1 + 2`.
    private def hoist_spans : Nil
      kept = 0
      loop do
        spans = @best.source.spans
        break if kept >= spans.size
        start, stop = spans[spans.size - 1 - kept]
        hoisted = spans.any? do |(from, upto)|
          start <= from && upto <= stop && upto - from < stop - start &&
            consider(choices[0...start] + choices[from...upto] + choices[stop..])
        end
        kept += 1 unless hoisted
      end
    end

    private def lower_choices : Nil
      (choices.size - 1).downto(0) do |index|
        lower(choices[index]? || 0_u64) { |value| replace({index => value}) || realign(index) }
        # A choice can be a set of bits: a flags enum, or the mantissa of a
        # float. The search above does not find a subset of the bits.
        63.downto(0) do |bit|
          choice = choices[index]? || 0_u64
          replace({index => choice ^ (1_u64 << bit)}) if choice.bit(bit) == 1
        end
      end
    end

    # Repairs the last replay, which had a smaller choice at *index* and was
    # not kept.
    #
    # A smaller choice can make a value shorter: a grid that has one column
    # less needs fewer cells. The replay then gave the choices that were left
    # over to the values after the grid, so the property got other values
    # there. This method considers a test case that has the choices of the
    # replay up to the end of the shorter value, and then the choices that
    # the best counterexample has after that value. Thus each later value
    # gets its own choices again.
    private def realign(index : Int32) : Bool
      replayed = @replayed
      # The spans of the replay by their start, the innermost first.
      theirs = replayed.spans.group_by(&.first)
      # Each span that is shorter in the replay: its start, its end in the
      # replay, and its end in the best counterexample.
      shorter = [] of {Int32, Int32, Int32}
      # A value and its first part start at the same choice, so more than one
      # span can have the same start. The loop goes from the outermost span
      # in, and `pop?` gives each of them the span of the replay that is as
      # deep.
      @best.source.spans.reverse_each do |(start, stop)|
        upto = theirs[start]?.try(&.pop?).try(&.last)
        shorter << {start, upto, stop} if upto && index < upto < stop
      end
      # The value that became shorter is the innermost one that contains the
      # choice. If none of them is shorter, it is the first value after the
      # choice. Each span after that value has its start in common with a
      # span of the replay only by chance, because the replay moved the
      # values there.
      inside, after = shorter.partition { |(start, _, _)| start <= index }
      _, upto, stop = inside.max_by? { |(start, _, stop)| {start, -stop} } || after.min? || return false
      consider(replayed.choices[0...upto] + choices[stop..])
    end

    # Lowers two choices in one step, because some properties fail only when
    # two values agree. The two choices are at the same place in two adjacent
    # values of the same size.
    private def lower_pairs : Nil
      spans = @best.source.spans.to_set
      spans.each do |(start, stop)|
        size = stop - start
        next unless spans.includes?({stop, stop + size})
        (start...stop).each { |left| lower_pair(left, left + size) }
      end
    end

    private def lower_pair(left : Int32, right : Int32) : Nil
      # Keeps the difference: [57, 57] becomes [0, 0].
      if (first = choices[left]?) && (second = choices[right]?)
        least = Math.min(first, second)
        lower(least) do |value|
          replace({left => first - (least - value), right => second - (least - value)})
        end
      end
      # Keeps the sum: [60, 70] becomes [0, 130].
      if (first = choices[left]?) && (second = choices[right]?) && second <= UInt64::MAX - first
        lower(first) { |value| replace({left => value, right => second + (first - value)}) }
      end
      # Takes the last choice that the second generator permits, because a
      # smaller first choice can need a second choice that is far from zero:
      # for `a * b > 99`, [60, 70] becomes [1, 9999]. The replay clamps the
      # second choice.
      if first = choices[left]?
        lower(first) { |value| replace({left => value, right => UInt64::MAX}) }
      end
    end

    # Swaps two adjacent values if that puts the simpler one first:
    # `{"b" => 0, "" => 0}` becomes `{"" => 0, "b" => 0}`.
    private def swap_spans : Nil
      index = 0
      loop do
        spans = @best.source.spans
        break if index >= spans.size
        start, middle = spans[index]
        spans.each do |(from, stop)|
          next unless from == middle
          swapped = choices[0...start] + choices[middle...stop] + choices[start...middle] + choices[stop..]
          break if swapped < choices && consider(swapped)
        end
        index += 1
      end
    end
  end
end
