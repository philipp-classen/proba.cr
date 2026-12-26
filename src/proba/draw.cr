module Proba
  class Source
    # Draws a value that matches *pattern*. A pattern is one of these:
    #
    # * a type, for each value that `Gen.for` generates for it
    # * a range of integers, floats or characters of one type, such as `1..6`
    #   or `'a'..'z'`
    # * a `Gen`
    # * a tuple or a named tuple of patterns, for a tuple of values
    #
    # ```
    # source.draw(String)             # => "x7"
    # source.draw(0.0..1.0)           # => 0.25
    # source.draw({Bool, 1..})        # => {true, 3}
    # source.draw({x: Int8, y: 0..9}) # => {x: -7, y: 2}
    # ```
    #
    # If a range is empty, the test case is discarded.
    def draw(pattern)
      start = @count
      value = generate(pattern)
      span(start)
      value
    end

    # :nodoc:
    #
    # The `check` macro draws each of its values with this method. The name
    # goes into the failure report.
    def draw(pattern, name : String, &)
      value = draw(pattern)
      @notes.try &.<<("#{name} = #{value.inspect}")
      yield value
    end

    # :nodoc:
    #
    # The `check` macro wraps its block in this method. Returns false if the
    # block returns false.
    #
    # The macro cannot compare in the captured block: Crystal 1.22.3 stops
    # with "Cast from Nil to Crystal::ProcInstanceType failed" if a captured
    # block ends with a call whose argument always raises, such as
    # `false != raise("x")`. This method can go when the compiler accepts
    # that code.
    def holds?(&) : Bool
      false != yield
    end

    # Draws an array of *min* to *max* elements that match *pattern*.
    protected def array(pattern, min : Int32, max : Int32?)
      array(pattern, min, max) { true }
    end

    # Draws an array of *min* to *max* elements that match *pattern*, without
    # the elements for which the block is falsey.
    protected def array(pattern, min : Int32, max : Int32?, &)
      if max && (max < min || max < 0)
        raise Discard.new("No collection has a size of #{min}..#{max}.")
      end
      array = [] of typeof(draw(pattern))
      rejected = 0
      budget = @budget
      until max && array.size >= max
        start = @count
        # A required element has no flag, so the shrinker cannot delete it.
        break unless array.size < min || more?
        # Each element gets the same budget. If the elements took their parts
        # from one budget in sequence, the first elements would be large and
        # the last ones empty.
        rest, @budget = @budget, budget // 2
        element = draw(pattern)
        @budget = rest
        # The span includes the flag. The shrinker deletes both together, and
        # the rest of the array stays aligned.
        span(start)
        if yield element
          array << element
          rejected = 0
        elsif array.size < min && (rejected += 1) == REJECTS
          # A rejected optional element is gone with its budget. A required
          # element is drawn again, which must not go on without end.
          raise Discard.new("A collection rejected #{REJECTS} elements in sequence.")
        end
      end
      # The collection is free for the value that contains it, so two
      # collections in one value have the same sizes on average.
      @budget = budget
      array
    end

    # Draws a slice of *min* to *max* elements that match *pattern*.
    protected def slice(pattern, min : Int32, max : Int32?)
      array = array(pattern, min, max)
      Slice.new(array.size) { |index| array[index] }
    end

    # Draws a value that matches one of *patterns*.
    protected def one_of(patterns : T) forall T
      {% begin %}
        case pick({{ T.size }})
        {% for index in 1...T.size %}
          when {{ index }} then draw(patterns[{{ index }}])
        {% end %}
        else draw(patterns[0])
        end
      {% end %}
    end

    # Returns the floats of type `F` at which most bugs occur.
    private def special(type : F.class) forall F
      {F.zero, -F.zero, F.new(1), F.new(-1), F::EPSILON, F::MIN_POSITIVE,
       F::MAX, F::MIN, F::INFINITY, -F::INFINITY, F::NAN}
    end

    # Returns a float of type `F` from random bits. Thus each exponent has
    # the same probability, and the float can be infinite or NaN.
    private def bits(type : F.class, random : Random) : Float64 forall F
      random.rand({{ F == Float32 ? UInt32 : UInt64 }}).unsafe_as(F).to_f64
    end

    # Draws a float of type `F`.
    protected def float(type : F.class) : F forall F
      float = float do |random|
        case random.rand(4)
        when 0 then special(F).sample(random).to_f64
        when 1 then bits(F, random)
        when 2 then random.rand(-100..100).to_f64
        else        random.rand(-1e6..1e6)
        end
      end
      F.new!(float)
    end

    # The surrogates U+D800 to U+DFFF are not characters. A position numbers
    # the characters without this gap.
    protected def self.position(char : Char) : Int32
      char.ord < 0xD800 ? char.ord : char.ord - 0x800
    end

    protected def self.char_at(position : Int) : Char
      (position < 0xD800 ? position : position + 0x800).chr
    end

    private def generate(gen : Gen(T)) : T forall T
      gen.generate(self)
    end

    private def generate(type : T.class) : T forall T
      Gen.for(type).generate(self)
    end

    private def generate(range : Range(T, Nil)) : T forall T
      generate(range.begin..T::MAX)
    end

    private def generate(range : Range(Nil, T)) : T forall T
      first = {% if T == Char %} Char::ZERO {% else %} T::MIN {% end %}
      generate(Range.new(first, range.end, range.excludes_end?))
    end

    private def generate(range : Range(T, T)) : T forall T
      # `Range#empty?` iterates, which a range of floats cannot do.
      empty = range.excludes_end? ? range.begin >= range.end : range.begin > range.end
      raise Discard.new("The range #{range} is empty.") if empty
      {% if T < Int::Primitive && T != Int128 && T != UInt128 %}
        int(range)
      {% elsif T < Float %}
        float(range)
      {% elsif T == Char %}
        positions = Range.new(Source.position(range.begin), Source.position(range.end), range.excludes_end?)
        Source.char_at(int(positions))
      {% else %}
        {% raise "No generator for a range of #{T}." %}
      {% end %}
    end

    private def generate(pattern : T) forall T
      {% if T < Tuple %}
        Tuple.new({% for index in 0...T.size %} draw(pattern[{{ index }}]), {% end %})
      {% elsif T < NamedTuple %}
        NamedTuple.new({% for key in T.keys %} {{ key.stringify }}: draw(pattern[{{ key.symbolize }}]), {% end %})
      {% elsif T < Range %}
        {% raise "No generator for #{T}. The two limits of a range must have the same type." %}
      {% else %}
        {% raise "#{T} is not a pattern. A pattern is a type, a range, a `Proba::Gen`, " \
                 "or a tuple or named tuple of patterns." %}
      {% end %}
    end

    # Draws an integer from *range*. The integer nearest to zero is the
    # simplest, and a positive integer is simpler than a negative one.
    #
    # A range of more than `UNIFORM` integers is not uniform: the three
    # integers at each limit, and the integers near the simplest one, occur
    # more frequently, because most bugs occur there.
    private def int(range : Range(I, I)) : I forall I
      low = range.begin
      high = range.excludes_end? ? range.end - 1 : range.end
      origin = I.zero.clamp(low, high)
      # A wrapping 64-bit subtraction gives the correct distance for each
      # integer type, also when the distance does not fit in `I`.
      above = high.to_u64! &- origin.to_u64!
      below = origin.to_u64! &- low.to_u64!
      last = above + below
      # The choices count up from the origin to *high*, and then down from
      # the origin to *low*. The shrinker searches for the smallest choice
      # that fails, and this order makes "fails from 1000 up" one interval.
      choice = choose(last) do |random|
        next random.rand(0_u64..last) if last < UNIFORM
        # The position of the integer in the range: *low* is at 0, the origin
        # is at *below*, and *high* is at *last*.
        position = case random.rand(8)
                   when 0 then random.rand(3_u64)
                   when 1 then last - random.rand(3_u64)
                   when 2 then random.rand((below - Math.min(below, 2_u64))..(below + Math.min(above, 2_u64)))
                   when 3, 4
                     # A random number of bits makes each size of integer
                     # equally frequent, from one digit to the full width of
                     # the range.
                     larger = Math.max(above, below)
                     distance = random.rand(0_u64..(larger >> random.rand(larger.bit_length + 1)))
                     down = distance > above || (distance <= below && random.next_bool)
                     down ? below - distance : below + distance
                   else random.rand(0_u64..last)
                   end
        position >= below ? position - below : above + (below - position)
      end
      offset = choice <= above ? choice : above &- choice
      I.new!(origin.to_u64! &+ offset)
    end

    # Draws a float from *range*. The float nearest to zero is the simplest,
    # and an integer is simpler than a float with a fraction.
    private def float(range : Range(F, F)) : F forall F
      low = range.begin
      high = range.excludes_end? ? range.end.prev_float : range.end
      float = float do |random|
        sampled = case random.rand(8)
                  when 0 then low.to_f64
                  when 1 then high.to_f64
                  when 2 then special(F).sample(random).to_f64
                  when 3 then random.rand(-100..100).to_f64
                  when 4 then random.rand(-1e6..1e6)
                  else        bits(F, random)
                  end
        next sampled if low <= sampled <= high
        if low.finite? && high.finite?
          ratio = random.rand
          # `low + (high - low) * ratio` overflows for a range wider than
          # `F::MAX`.
          (low * (1 - ratio) + high * ratio).to_f64
        elsif low.finite?
          low.to_f64 + sampled.abs
        else
          # If no limit is finite, only NaN is outside the range. The result
          # is then NaN, which becomes zero below.
          high.to_f64 - sampled.abs
        end
      end
      # A replay can decode to any float, also to NaN. To clamp it would make
      # the far limit of the range simpler than the floats inside.
      float = F.new!(float)
      low <= float <= high ? float : F.zero.clamp(low, high)
    end

    # Draws a float as three choices: its integer part, its fraction and its
    # sign. The block picks the random float.
    private def float(& : Random -> Float64) : Float64
      sampled = 0.0
      whole = choose(FloatCode::MAX_WHOLE) do |random|
        sampled = yield random
        FloatCode.whole(sampled.abs)
      end
      fraction = choose(FloatCode::MAX_FRACTION) { FloatCode.fraction(sampled.abs) }
      # `sampled < 0` is false for -0.0.
      negative = choose(1) { sampled.sign_bit < 0 ? 1_u64 : 0_u64 } == 1
      magnitude = FloatCode.decode(whole, fraction)
      negative ? -magnitude : magnitude
    end
  end
end
