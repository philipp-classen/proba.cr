require "spec"
require "../src/proba"

include Proba

describe Array do
  check "keeps its elements when sorted", list: Array(Int32) do
    list.sort.tally.should eq(list.tally)
  end

  check "is in order when sorted", list: Array(Int32) do
    list.sort.each_cons_pair { |a, b| a.should be <= b }
  end

  check "reverses the order of two joined parts", a: Array(String), b: Array(String) do
    (a + b).reverse.should eq(b.reverse + a.reverse)
  end

  check "rotates back", list: Array(Char), index: 0...list.size do
    list.rotate(index).rotate(-index).should eq(list)
  end

  check "sorts each order of its elements to the same list", list: Array(Int32), mixed: Gen.shuffled(list) do
    mixed.sort.should eq(list.sort)
  end

  check "finds with a binary search what a full search finds", sorted: Gen.array(Int8).map(&.sort), target: Int8 do
    # Without a target that is in the list, the check would test only the
    # search for an element that is not there.
    cover sorted.includes?(target)
    found = sorted.bsearch { |element| element >= target }
    found.should eq(sorted.find { |element| element >= target })
  end
end
