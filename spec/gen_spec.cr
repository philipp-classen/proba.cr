require "./spec_helper"

describe Proba::Gen do
  describe ".new" do
    it "generates what the block draws from the source" do
      pairs = Gen.new do |source|
        string = source.draw(Gen.string(size: 1..))
        {string, source.draw(0...string.size)}
      end
      pairs.sample(200).each { |(string, index)| string[index].should be_a(Char) }
    end
  end

  describe ".for" do
    it "returns the generator for a type, for a range and for a tuple" do
      Gen.for(Bool).should be_a(Gen(Bool))
      Gen.for(1..6).should be_a(Gen(Int32))
      Gen.for({Bool, 'a'..'z'}).should be_a(Gen({Bool, Char}))
    end

    it "returns a generator as it is" do
      gen = Gen.array(Bool)
      Gen.for(gen).should eq(gen)
    end
  end

  describe "#map" do
    it "generates the block results" do
      Gen.for(0..9).map { |x| x * 2 }.sample(200).uniq!.sort!.should eq([0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
    end
  end

  describe "#select" do
    it "generates only the values that the block accepts" do
      Gen.for(Int32).select(&.even?).sample(200).all?(&.even?).should be_true
    end

    it "makes the check give up if the block accepts no value" do
      report(n: Gen.for(Int32).select { |_| false }) { true }
        .should contain("The last reason: `select` rejected 100 values in sequence.")
    end
  end

  describe "#reject" do
    it "generates only the values that the block does not accept" do
      Gen.for(String).reject(&.empty?).sample(200).none?(&.empty?).should be_true
    end
  end

  describe "#sample" do
    it "returns the given number of values" do
      Gen.for(Int32).sample.size.should eq(10)
      Gen.for(Int32).sample(3).size.should eq(3)
    end

    it "returns small and large values" do
      sizes = Gen.for(Array(Bool)).sample(20).map(&.size)
      sizes.min.should be < 3
      sizes.max.should be > 10
    end

    it "returns other values each time" do
      Gen.for(Int64).sample(20).should_not eq(Gen.for(Int64).sample(20))
    end
  end

  describe ".just" do
    it "generates the value only" do
      Gen.just(:only).sample(20).uniq!.should eq([:only])
    end
  end

  describe ".element_of" do
    it "generates each element" do
      Gen.element_of(%w[north east south west]).sample(200).uniq!.sort!.should eq(%w[east north south west])
    end

    it "discards the test case if the collection is empty" do
      check(list: Array(Int8), element: Gen.element_of(list)) { list.includes?(element) }
      report(element: Gen.element_of([] of Int8)) { true }.should contain("`element_of` got no values.")
    end
  end

  describe ".shuffled" do
    it "generates each order of the elements" do
      Gen.shuffled([1, 2, 3]).sample(300).uniq!.sort!.should eq([1, 2, 3].permutations.sort!)
      Gen.shuffled({'a', 'b'}).sample(50).uniq!.sort!.should eq([['a', 'b'], ['b', 'a']])
      Gen.shuffled([] of Int32).sample(3).uniq!.should eq([[] of Int32])
    end

    it "does not change the collection" do
      list = [3, 1, 2]
      Gen.shuffled(list).sample(50)
      list.should eq([3, 1, 2])
    end

    it "takes a collection that an earlier value gives" do
      check(list: Array(Int8), mixed: Gen.shuffled(list)) { mixed.sort.should eq(list.sort) }
    end
  end

  describe ".one_of" do
    it "generates the values of each pattern" do
      values = Gen.one_of(Nil, 0..9, String).sample(300)
      values.should be_a(Array(Int32 | String?))
      values.map(&.class).uniq!.size.should eq(3)
    end
  end

  describe ".array" do
    it "generates arrays of any size" do
      sizes = Gen.array(Int32).sample(300).map(&.size)
      sizes.should contain(0)
      sizes.max.should be > 20
    end

    it "generates arrays of an exact size" do
      Gen.array(1..6, size: 2).sample(100).each do |dice|
        dice.size.should eq(2)
        dice.each { |die| (1..6).should contain(die) }
      end
    end

    it "discards the test case if no array has the size" do
      report(list: Gen.array(Bool, size: 5..2)) { true }.should contain("The last reason: No collection has a size of 5..2.")
      report(list: Gen.array(Bool, size: -1)) { true }.should contain("The last reason: No collection has a size of -1..-1.")
      check(count: 0..5, list: Gen.array(Bool, size: count..3)) { count <= list.size <= 3 }
    end

    it "generates arrays of a size in a range" do
      Gen.array(Bool, size: 2..5).sample(300).map(&.size).uniq!.sort!.should eq([2, 3, 4, 5])
      Gen.array(Bool, size: 2...5).sample(300).map(&.size).uniq!.sort!.should eq([2, 3, 4])
      Gen.array(Bool, size: 3..).sample(300).min_of(&.size).should eq(3)
      Gen.array(Bool, size: ..3).sample(300).map(&.size).uniq!.sort!.should eq([0, 1, 2, 3])
    end

    it "takes a pattern for the elements" do
      Gen.array({Bool, 'a'..'c'}).should be_a(Gen(Array({Bool, Char})))
      Gen.array(Gen.array(Int8)).should be_a(Gen(Array(Array(Int8))))
    end
  end

  describe ".slice" do
    it "generates slices of a size in a range" do
      Gen.slice(UInt8, size: 4).sample(50).each do |bytes|
        bytes.should be_a(Bytes)
        bytes.size.should eq(4)
      end
      Gen.slice(1..6, size: 2..3).sample(300).map(&.size).uniq!.sort!.should eq([2, 3])
      Gen.slice(Bool).sample(300).max_of(&.size).should be > 20
    end
  end

  describe ".set" do
    it "generates sets of a size in a range" do
      Gen.set(0..9, size: 3).sample(100).map(&.size).uniq!.should eq([3])
      Gen.set(Int32, size: 2..4).sample(300).map(&.size).uniq!.sort!.should eq([2, 3, 4])
      Gen.set(Int8).should be_a(Gen(Set(Int8)))
    end

    it "generates a set of all values that the elements can have" do
      Gen.set(1..6, size: 6).sample(100).uniq!.should eq([(1..6).to_set])
      Gen.set(1..100, size: 50).sample(100).map(&.size).uniq!.should eq([50])
    end

    it "generates each set of elements that have few values" do
      Gen.set(Bool).sample(300).uniq!.size.should eq(4)
    end

    it "makes the check give up if the elements have too few values" do
      report(set: Gen.set(Bool, size: 3)) { set.size == 3 }
        .should contain("A collection rejected 100 elements in sequence.")
    end
  end

  describe ".hash" do
    it "generates hashes of a size in a range" do
      Gen.hash('a'..'c', Bool, size: 1..).sample(100).each do |hash|
        hash.should be_a(Hash(Char, Bool))
        (1..3).should contain(hash.size)
      end
      Gen.hash(Int32, String, size: 2).sample(100).map(&.size).uniq!.should eq([2])
    end

    it "generates a hash of all values that the keys can have" do
      Gen.hash('a'..'j', Int8, size: 10).sample(100).map(&.keys.sort!).uniq!.should eq([('a'..'j').to_a])
    end
  end

  describe ".string" do
    it "generates strings of any characters by default" do
      Gen.string.sample(300).join.chars.uniq!.size.should be > 100
    end

    it "generates strings of the given characters and size" do
      Gen.string('a'..'c', size: 1..4).sample(300).each do |string|
        string.should match(/\A[abc]{1,4}\z/)
      end
    end
  end
end
