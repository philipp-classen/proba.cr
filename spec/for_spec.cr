require "./spec_helper"

private enum Color
  Red
  Green
  Blue
end

@[Flags]
private enum Access
  Read
  Write
  Execute = 16
end

private record Point, x : Int32, y : Int32

private record Pair(T), left : T, right : T

private record Line, from : Point, to : Point?, label : String

private class Tree
  getter left : Tree?
  getter right : Tree?

  def initialize(@left : Tree?, @right : Tree?)
  end

  def size : Int32
    1 + (left.try(&.size) || 0) + (right.try(&.size) || 0)
  end
end

private class Rose
  getter children : Array(Rose)

  def initialize(@children : Array(Rose))
  end

  def size : Int32
    1 + children.sum(&.size)
  end

  def depth : Int32
    1 + (children.max_of?(&.depth) || 0)
  end
end

private class Animal
  getter name : String

  def initialize(@name : String)
  end
end

private class Puppy < Animal
  def initialize(name : String, @age : Int8)
    super(name)
  end
end

private record Owner, pet : Animal, other : Animal?, pets : Array(Animal)

private abstract struct Shape
end

private record Circle < Shape, radius : Float64

private record Square < Shape, side : Float64

private module Named
end

private record Cat, name : String do
  include Named
end

private record Dog, name : String do
  include Named
end

private record Unit

# The subtype that contains the type again comes first. A generator that takes
# the first subtype when the test case must not grow does not end.
private abstract class Expr
end

private class Add < Expr
  getter left : Expr
  getter right : Expr

  def initialize(@left : Expr, @right : Expr)
  end
end

private class Group < Expr
  getter inner : Wrapped

  def initialize(@inner : Wrapped)
  end
end

private record Wrapped, expr : Expr

private class Num < Expr
  getter value : Point

  def initialize(@value : Point)
  end
end

private def depth(expr : Expr) : Int32
  case expr
  when Add   then 1 + Math.max(depth(expr.left), depth(expr.right))
  when Group then 1 + depth(expr.inner.expr)
  else            0
  end
end

private class Cons
  getter tail : Cons | Empty

  def initialize(@tail : Cons | Empty)
  end
end

private record Empty

private def length(list : Cons | Empty) : Int32
  list.is_a?(Cons) ? 1 + length(list.tail) : 0
end

private record Even, value : Int32

def Proba::Gen.for(type : Even.class)
  Gen.new { |source| Even.new(source.draw(-1000..1000) * 2) }
end

private record Clock, hour : Int32, minute : Int32, label : String

def Proba::Gen.for(type : Clock.class)
  Gen.for(Clock, hour: 0..23, minute: 0..59)
end

private alias Json = (Bool | Int64 | String | Array(Json) | Hash(String, Json))?

# Returns many values of *type*.
private def values(type : T.class, count = 2000) : Array(T) forall T
  Gen.for(type).sample(count)
end

describe Proba::Gen do
  describe ".for" do
    it "generates nil and both booleans" do
      values(Nil).uniq!.should eq([nil])
      values(Bool).uniq!.sort_by!(&.to_unsafe).should eq([false, true])
    end

    {% for type in %w[Int8 Int16 Int32 Int64 UInt8 UInt16 UInt32 UInt64] %}
      it "generates the limits of {{ type.id }}, and small integers" do
        values = values({{ type.id }}, 5000)
        values.should contain({{ type.id }}::MIN)
        values.should contain({{ type.id }}::MAX)
        values.should contain({{ type.id }}.new(0))
        values.should contain({{ type.id }}.new(1))
      end
    {% end %}

    {% for type in %w[Float32 Float64] %}
      it "generates the special values of {{ type.id }}" do
        values = values({{ type.id }}, 5000)
        values.any?(&.nan?).should be_true
        values.should contain({{ type.id }}::INFINITY)
        values.should contain(-{{ type.id }}::INFINITY)
        values.should contain({{ type.id }}::MAX)
        values.should contain({{ type.id }}::MIN_POSITIVE)
        values.any? { |value| value == 0 && value.sign_bit < 0 }.should be_true
        values.any? { |value| value == 0 && value.sign_bit > 0 }.should be_true
        values.any? { |value| value.finite? && value != value.round }.should be_true
      end
    {% end %}

    it "generates characters in and outside of ASCII" do
      chars = values(Char, 5000)
      chars.count(&.ascii_letter?).should be > 1000
      chars.any?(&.ascii_control?).should be_true
      chars.any? { |char| char.ord > 0xFFFF }.should be_true
    end

    it "generates empty strings, long strings, and strings outside of ASCII" do
      strings = values(String)
      strings.should contain("")
      strings.max_of(&.size).should be > 30
      strings.any? { |string| !string.ascii_only? }.should be_true
      strings.all?(&.valid_encoding?).should be_true
    end

    it "generates each member of an enum" do
      values(Color).uniq!.sort!.should eq([Color::Red, Color::Green, Color::Blue])
    end

    it "generates each combination of a flags enum" do
      values(Access).uniq!.size.should eq(8)
    end

    it "generates arrays, sets, hashes and slices" do
      values(Array(Int8)).max_of(&.size).should be > 20
      values(Set(Int8)).max_of(&.size).should be > 20
      values(Hash(Int8, String)).max_of(&.size).should be > 5
      values(Bytes).max_of(&.size).should be > 20
      values(Array(Array(Bool))).any? { |outer| outer.size > 1 && outer.any? { |inner| inner.size > 1 } }.should be_true
    end

    it "generates at most 100 elements above the smallest size of a collection" do
      values(Array(Bool)).max_of(&.size).should be <= 100
      values(String).max_of(&.size).should be <= 100
    end

    it "generates the last elements of a collection like the first" do
      lists = Gen.array(String, size: 300).sample(50)
      lists.sum { |list| list.last(100).count { |string| !string.empty? } }.should be > 2000
      lists = Gen.array(Int32?, size: 300).sample(50)
      lists.sum { |list| list.last(100).count { |value| !value.nil? } }.should be > 1000
      rows = values(Array(Array(String))).select { |row| row.size >= 4 }
      rows.sum(&.[3].size).should be > rows.sum(&.[0].size) // 2
    end

    it "generates two collections in one value with the same sizes" do
      pairs = values(Tuple(Array(Int8), Array(Int8)))
      first = pairs.sum(&.[0].size)
      second = pairs.sum(&.[1].size)
      (first - second).abs.should be < first // 4
    end

    it "generates tuples and named tuples" do
      values(Tuple(Bool, Color)).uniq!.size.should eq(6)
      values(NamedTuple(flag: Bool, color: Color?)).uniq!.size.should eq(8)
    end

    it "generates each type of a union" do
      values(Int32 | String | Nil).map(&.class).uniq!.size.should eq(3)
      values(Bool?).uniq!.size.should eq(3)
    end

    it "builds a record from generated fields" do
      points = values(Point)
      points.map(&.x).uniq!.size.should be > 100
      points.map(&.y).uniq!.size.should be > 100
      values(Pair(Bool)).uniq!.size.should eq(4)
    end

    it "builds a record that contains records" do
      lines = values(Line)
      lines.any?(&.to.nil?).should be_true
      lines.any? { |line| line.to && !line.label.empty? }.should be_true
    end

    it "builds finite values of a type that contains itself" do
      sizes = values(Tree).map(&.size)
      sizes.min.should eq(1)
      sizes.max.should be > 10
      sizes.max.should be <= 101
      values(Json).any?(Array).should be_true
    end

    it "builds finite values of a type that contains itself in a collection" do
      roses = values(Rose, 300)
      roses.min_of(&.size).should eq(1)
      roses.max_of(&.size).should be > 100
      # The budget of 100 is empty after it is halved 7 times.
      roses.max_of(&.depth).should eq(8)
    end

    it "builds a class that has subclasses, but not the subclasses" do
      values(Animal).map(&.class).uniq!.should eq([Animal])
      owners = values(Owner)
      owners.map(&.pet.class).uniq!.should eq([Animal])
      owners.compact_map(&.other).map(&.class).uniq!.should eq([Animal])
      owners.flat_map(&.pets).map(&.class).uniq!.should eq([Animal])
      values(Puppy).map(&.class).uniq!.should eq([Puppy])
    end

    it "builds finite values of an abstract type whose first subtype contains the type" do
      depths = values(Expr).map { |expr| depth(expr) }
      depths.count(0).should be > 200
      depths.max.should be > 5
      values(Array(Wrapped), 200).sum(&.size).should be > 200
    end

    it "builds finite values of a union whose first type contains the union" do
      lengths = values(Cons | Empty).map { |list| length(list) }
      lengths.count(0).should be > 200
      lengths.max.should be > 5
    end

    it "builds a type that has no instance variables" do
      values(Unit, 10).uniq!.should eq([Unit.new])
    end

    it "generates the subtypes of an abstract type and of a module" do
      values(Shape).map(&.class).uniq!.size.should eq(2)
      values(Array(Named)).flatten.map(&.class).uniq!.size.should eq(2)
    end

    it "uses an overload for a type" do
      values(Even).all?(&.value.even?).should be_true
      values(Array(Even)).flatten.all?(&.value.even?).should be_true
      values(Tuple(Even, Bool)).all?(&.[0].value.even?).should be_true
      values(Even?).compact.all?(&.value.even?).should be_true
    end

    it "builds a type from the patterns for its instance variables, and from the types of the others" do
      points = Gen.for(Point, y: 0..9).sample(2000)
      points.map(&.y).uniq!.sort!.should eq((0..9).to_a)
      points.map(&.x).uniq!.size.should be > 100
      Gen.for(Line, from: Gen.just(Point.new(1, 2)), label: Gen.string('a'..'c', size: 1)).sample(200).each do |line|
        line.from.should eq(Point.new(1, 2))
        %w[a b c].should contain(line.label)
      end
      Gen.for(Animal, name: Gen.just("Rex")).sample(5).map(&.name).uniq!.should eq(["Rex"])
      Gen.for(Pair(Bool), left: Gen.just(true)).sample(200).uniq!.size.should eq(2)
    end

    it "does not use the overload for a type that it builds from patterns" do
      Gen.for(Even, value: 1..1).sample(5).map(&.value).uniq!.should eq([1])
      clocks = values(Array(Clock)).flatten
      clocks.map(&.hour).uniq!.sort!.should eq((0..23).to_a)
      clocks.map(&.minute).uniq!.sort!.should eq((0..59).to_a)
      clocks.map(&.label).uniq!.size.should be > 100
    end
  end
end
