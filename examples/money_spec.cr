require "spec"
require "../src/proba"

include Proba

private enum Currency
  EUR
  USD
  JPY
end

# An amount of money in the smallest unit of its currency.
private record Money, units : Int64, currency : Currency do
  def +(other : Money) : Money
    raise ArgumentError.new("Cannot add #{other.currency} to #{currency}") unless currency == other.currency
    Money.new(units + other.units, currency)
  end

  # Divides the amount into *count* parts that differ by one unit at most.
  def split(count : Int32) : Array(Money)
    share, rest = units.divmod(count)
    Array.new(count) { |index| Money.new(index < rest ? share + 1 : share, currency) }
  end
end

# Proba can build a `Money` from its fields. This generator limits the
# amounts, so that the sum of two amounts does not overflow. The currency
# comes from its type.
def Gen.for(type : Money.class)
  Gen.for(Money, units: -1_000_000_i64..1_000_000_i64)
end

describe Money do
  check "adds in any order", a: Money, b: Money do
    assume a.currency == b.currency
    (a + b).should eq(b + a)
  end

  check "loses no unit in a split", money: Money, count: 1..12 do
    parts = money.split(count)
    parts.sum(&.units).should eq(money.units)
    (parts.max_of(&.units) - parts.min_of(&.units)).should be <= 1
  end

  check "refuses to add two currencies", a: Money, b: Money do
    assume a.currency != b.currency
    expect_raises(ArgumentError) { a + b }
  end
end
