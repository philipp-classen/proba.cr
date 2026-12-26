require "spec"
require "json"
require "../src/proba"

include Proba

# Proba can build a `JSON::Any` from its instance variable, but then a number
# can be NaN or infinity, which JSON does not have. This generator draws
# finite numbers. An array or an object contains `JSON::Any` again.
def Gen.for(type : JSON::Any.class)
  Gen.new do |source|
    JSON::Any.new(source.draw(Gen.one_of(Nil, Bool, Int64, -1e9..1e9, String,
      Array(JSON::Any), Hash(String, JSON::Any))))
  end
end

describe JSON do
  check "parses what it generates", document: JSON::Any do
    JSON.parse(document.to_json).should eq(document)
  end

  check "parses what it prints with indentation", document: JSON::Any do
    JSON.parse(document.to_pretty_json).should eq(document)
  end

  check "keeps the keys of an object in order", object: Hash(String, Int32) do
    JSON.parse(object.to_json).as_h.keys.should eq(object.keys)
  end
end
