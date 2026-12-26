module Proba
  # Generates random values of type `T`, and simpler ones when a check fails.
  #
  # A method that takes a pattern accepts a generator, a type, a range, or a
  # tuple or named tuple of patterns. See `Source#draw`.
  #
  # ```
  # two_dice = Gen.array(1..6, size: 2)
  # even = Gen.for(0..1000).map { |x| x * 2 }
  # name = Gen.string('a'..'z', size: 1..)
  # optional = Gen.one_of(Nil, name)
  #
  # two_dice.sample(3) # => [[2, 6], [1, 1], [5, 3]]
  # ```
  struct Gen(T)
    # `select` discards the test case after this many rejected values in
    # sequence.
    private ATTEMPTS = 100

    # Creates a generator from a block.
    #
    # The block must take its randomness only from the source, because the
    # shrinker replays the choices of the source.
    #
    # ```
    # # Generates a string and one of its characters.
    # Gen.new do |source|
    #   string = source.draw(Gen.string(size: 1..))
    #   {string, string[source.draw(0...string.size)]}
    # end
    # ```
    def initialize(&@generate : Source -> T)
    end

    # Protected, because `Source#draw` is the way to generate a value. It also
    # records the span that the shrinker deletes.
    protected def generate(source : Source) : T
      @generate.call(source)
    end

    # Returns the generator for *pattern*.
    def self.for(pattern)
      Gen.new(&.draw(pattern))
    end

    # Returns *gen*.
    def self.for(gen : Gen(U)) : Gen(U) forall U
      gen
    end

    # Returns a generator of the block results.
    def map(&block : T -> U) : Gen(U) forall U
      Gen(U).new { |source| block.call(source.draw(self)) }
    end

    # Returns a generator of the values for which the block is truthy.
    #
    # If the block rejects most values, the check gives up. Then build the
    # values directly with `map` or `new`.
    def select(&block : T -> _) : Gen(T)
      Gen(T).new do |source|
        attempt = 1
        loop do
          value = source.draw(self)
          break value if block.call(value)
          raise Discard.new("`select` rejected #{ATTEMPTS} values in sequence.") if attempt == ATTEMPTS
          attempt += 1
        end
      end
    end

    # Returns a generator of the values for which the block is falsey.
    def reject(&block : T -> _) : Gen(T)
      self.select { |value| !block.call(value) }
    end

    # Returns *count* random values, small and large ones. Use it to see what
    # a generator produces.
    def sample(count : Int32 = 10) : Array(T)
      seed = Random.rand(UInt64)
      source = Source.new
      Array.new(count) { |index| source.attempt(seed, index) { source.draw(self) } }
    end

    # Generates *value* only.
    def self.just(value : U) : Gen(U) forall U
      Gen.new { |_source| value }
    end

    # Generates the elements of *values*. The first element is the simplest.
    # If *values* is empty, the test case is discarded.
    def self.element_of(values : Indexable(U)) : Gen(U) forall U
      Gen.new do |source|
        raise Discard.new("`element_of` got no values.") if values.empty?
        values[source.choose(values.size.to_u64 - 1)]
      end
    end

    # Generates arrays that have the elements of *values* in each order. The
    # order of *values* is the simplest.
    def self.shuffled(values : Indexable(U)) : Gen(Array(U)) forall U
      Gen.new do |source|
        array = Array.new(values.size) { |index| values[index] }
        # Each choice selects the element for one place from the elements
        # that are left. A choice of 0 keeps the element that is there.
        (0...array.size - 1).each do |index|
          array.swap(index, index + source.choose((array.size - 1 - index).to_u64).to_i)
        end
        array
      end
    end

    # Generates the values that match one of *patterns*. The first pattern
    # must be the simplest: the shrinker prefers it, and a generator that
    # contains itself takes it to end.
    def self.one_of(*patterns)
      Gen.new(&.one_of(patterns))
    end

    # Generates arrays of values that match *elements*. *size* is the number
    # of elements: an integer or a range. Without it, the smallest size is 0.
    # An array has at most 100 elements more than its smallest size.
    def self.array(elements, size = nil)
      min, max = bounds(size)
      Gen.new(&.array(elements, min, max))
    end

    # Generates slices of values that match *elements*. See `array` for
    # *size*.
    def self.slice(elements, size = nil)
      min, max = bounds(size)
      Gen.new(&.slice(elements, min, max))
    end

    # Generates sets of values that match *elements*. See `array` for *size*.
    def self.set(elements, size = nil)
      min, max = bounds(size)
      Gen.new do |source|
        set = Set(typeof(source.draw(elements))).new
        source.array(elements, min, max) { |element| set.add?(element) }
        set
      end
    end

    # Generates hashes of keys and values that match the two patterns. See
    # `array` for *size*.
    def self.hash(keys, values, size = nil)
      min, max = bounds(size)
      Gen.new do |source|
        seen = Set(typeof(source.draw(keys))).new
        source.array({keys, values}, min, max) { |(key, _)| seen.add?(key) }.to_h
      end
    end

    # Generates strings of characters that match *chars*. See `array` for
    # *size*.
    def self.string(chars = Char, size = nil) : Gen(String)
      array(chars, size).map(&.join)
    end

    # Returns the smallest and the largest size that *size* permits.
    private def self.bounds(size : Nil) : {Int32, Int32?}
      {0, nil}
    end

    private def self.bounds(size : Int32) : {Int32, Int32?}
      {size, size}
    end

    private def self.bounds(size : Range) : {Int32, Int32?}
      max = size.end
      max -= 1 if max && size.excludes_end?
      {size.begin || 0, max}
    end
  end
end
