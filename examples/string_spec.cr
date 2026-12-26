require "spec"
require "../src/proba"

include Proba

describe String do
  check "adds the sizes of two joined strings", a: String, b: String do
    (a + b).size == a.size + b.size
  end

  check "joins what it splits", text: String, separator: Gen.string(size: 1..2) do
    text.split(separator).join(separator).should eq(text)
  end

  check "parses the number that it prints", number: Int64, base: 2..36 do
    number.to_s(base).to_i64(base).should eq(number)
  end

  check "has no lowercase letter after upcase", text: Gen.string('a'..'z') do
    text.upcase.each_char.none?(&.ascii_lowercase?)
  end

  check "counts the characters of a hex dump", bytes: Bytes do
    bytes.hexstring.size.should eq(bytes.size * 2)
    bytes.hexstring.hexbytes.should eq(bytes)
  end
end
