require "./spec_helper"

# Returns many values that match *pattern*.
private def draw(pattern, count = 2000)
  Gen.for(pattern).sample(count)
end

describe Proba::Source do
  describe "#draw" do
    it "draws each integer of a small range" do
      draw(1..6).uniq!.sort!.should eq([1, 2, 3, 4, 5, 6])
      draw(-2...2).uniq!.sort!.should eq([-2, -1, 0, 1])
      draw(7_u8..7_u8).uniq!.should eq([7_u8])
    end

    it "draws the limits of a large range, and the integers near zero" do
      values = draw(-1000..100_000, 5000)
      values.min.should eq(-1000)
      values.max.should eq(100_000)
      values.should contain(0)
      values.all? { |value| -1000 <= value <= 100_000 }.should be_true
    end

    it "draws zero and the limits of each integer type frequently" do
      {% for type in [Int8, UInt8, Int64, UInt64] %}
        values = draw({{ type }})
        values.count({{ type }}::MIN).should be > 20
        values.count({{ type }}::MAX).should be > 20
        values.count(0).should be > 20
      {% end %}
    end

    it "draws from a range of each integer type" do
      draw(Int8::MIN..Int8::MAX, 20_000).uniq!.size.should eq(256)
      draw(UInt64::MAX - 2..UInt64::MAX).uniq!.sort!.should eq([UInt64::MAX - 2, UInt64::MAX - 1, UInt64::MAX])
      draw(Int64::MIN..Int64::MIN + 1).uniq!.sort!.should eq([Int64::MIN, Int64::MIN + 1])
      values = draw(Int64::MIN..Int64::MAX, 5000)
      values.should contain(Int64::MIN)
      values.should contain(Int64::MAX)
    end

    it "draws from a range without a limit" do
      draw(250_u8..).uniq!.sort!.should eq([250_u8, 251_u8, 252_u8, 253_u8, 254_u8, 255_u8])
      draw(..-126_i8).uniq!.sort!.should eq([-128_i8, -127_i8, -126_i8])
      draw(...-126_i8).uniq!.sort!.should eq([-128_i8, -127_i8])
      draw(1.., 5000).minmax.should eq({1, Int32::MAX})
      draw(..'c', 5000).minmax.should eq({'\0', 'c'})
      draw('\u{10FFFD}'..).uniq!.sort!.should eq(['\u{10FFFD}', '\u{10FFFE}', '\u{10FFFF}'])
    end

    it "draws floats from a range" do
      values = draw(-1.5..2.5, 5000)
      values.all? { |value| -1.5 <= value <= 2.5 }.should be_true
      values.should contain(-1.5)
      values.should contain(2.5)
      values.should contain(0.0)
      values.uniq!.size.should be > 1000
    end

    it "does not draw the end of an exclusive range of floats" do
      values = draw(0.0...1.0, 5000)
      values.all? { |value| 0.0 <= value < 1.0 }.should be_true
      values.should contain(1.0.prev_float)
    end

    it "draws small and large floats from a wide range" do
      values = draw(0.0.., 5000)
      values.all? { |value| 0.0 <= value <= Float64::MAX }.should be_true
      values.count { |value| value < 1000 }.should be > 500
      values.count { |value| value > 1e100 }.should be > 500
      draw(..0_f32).all? { |value| Float32::MIN <= value <= 0 }.should be_true
    end

    it "draws small and large floats from a range with an infinite limit" do
      values = draw(2.5..Float64::INFINITY, 5000)
      values.all? { |value| value >= 2.5 }.should be_true
      (100..1500).should contain(values.count(&.infinite?))
      values.count { |value| value < 1000 }.should be > 500
      values = draw(-Float32::INFINITY..-2.5_f32, 5000)
      values.all? { |value| value <= -2.5 }.should be_true
      (100..1500).should contain(values.count(&.infinite?))
      draw(-Float64::INFINITY..Float64::INFINITY, 5000).count(&.finite?).should be > 2500
    end

    it "draws negative zero from a range of floats that contains zero" do
      draw(-1.0..1.0, 5000).any? { |value| value.zero? && value.sign_bit < 0 }.should be_true
    end

    it "draws each character of a range" do
      draw('a'..'e').uniq!.sort!.should eq(['a', 'b', 'c', 'd', 'e'])
      draw('a'...'c').uniq!.sort!.should eq(['a', 'b'])
    end

    it "draws no surrogate from a range of characters" do
      draw('\uD7FE'..'\uE001').uniq!.sort!.should eq(['\uD7FE', '\uD7FF', '\uE000', '\uE001'])
    end

    it "draws a tuple for a tuple of patterns" do
      values = draw({Bool, 1..3, 'x'..'y'})
      values.should be_a(Array({Bool, Int32, Char}))
      values.uniq!.size.should eq(12)
    end

    it "draws a named tuple for a named tuple of patterns" do
      values = draw({flag: Bool, digit: 0..9, pair: {Int8, Int8}})
      values.should be_a(Array(NamedTuple(flag: Bool, digit: Int32, pair: {Int8, Int8})))
      values.map(&.[:digit]).uniq!.size.should eq(10)
    end

    it "draws from a generator" do
      draw(Gen.for(0..4).map { |x| x * x }).uniq!.sort!.should eq([0, 1, 4, 9, 16])
    end

    it "discards the test case if a range is empty" do
      report(n: 1..0) { true }.should contain("The last reason: The range 1..0 is empty.")
      report(n: 1.0...1.0) { true }.should contain("The last reason: The range 1.0...1.0 is empty.")
      report(c: 'b'..'a') { true }.should contain("The last reason: The range 'b'..'a' is empty.")
    end

    it "skips the test cases for which a range is empty" do
      check list: Array(Int32), index: 0...list.size do
        list.empty?.should be_false
      end
    end
  end
end
