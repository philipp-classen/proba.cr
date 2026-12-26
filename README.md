# Proba

Proba is a property-based testing library for Crystal, like QuickCheck for
Haskell. A property is a rule that your code obeys for all values. Proba tests
the rule with random values. If some values break the rule, Proba reports the
simplest ones.

*Proba* is Latin. It means "test it" and "prove it".

```crystal
require "spec"
require "proba"

include Proba

describe Array do
  check "rotates back", list: Array(Int32), index: 0...list.size do
    list.rotate(index).rotate(-index).should eq(list)
  end

  check "is its own reverse", list: Array(Int32) do
    list.reverse.should eq(list)
  end
end
```

The first property holds. The second property is wrong, and the report shows
the simplest list that breaks it:

```
  1) Array(T) is its own reverse
     Failure/Error: list.reverse.should eq(list)

       Falsified at test 2 (PROBA_SEED=1468520576):

         list = [0, 1]

       Expected: [0, 1]
            got: [1, 0]
```

- **Values from types.** A type, a range or a generator says what to generate.
  Proba builds your records, enums, unions, abstract types and recursive types
  without more code.
- **The simplest failure.** Proba shrinks each failure. You write no code for
  that, also not for your own generators.
- **All CPUs.** A long check runs on all CPUs. The result does not depend on
  the number of threads.
- **The same failure again.** Each report shows a seed, and the seed generates
  the same values again.
- **The cases that you name.** With `cover`, a check fails if its values never
  have a case that it must test.

## Installation

1. Add the dependency to your `shard.yml`:

   ```yaml
   development_dependencies:
     proba:
       github: philipp-classen/proba.cr
   ```

2. Run `shards install`

Proba needs Crystal 1.22.0 or later.

## Usage

```crystal
require "spec"
require "proba"

include Proba
```

`include Proba` gives you the short names `check`, `assume`, `cover` and `Gen`.
Without it, write `Proba.check`, `Proba.assume`, `Proba.cover` and
`Proba::Gen`.

### Properties

`check` takes named values and a block. The block is the property, and it uses
each value by its name:

```crystal
it "adds in any order" do
  check a: Int32, b: Int32 do
    (a &+ b).should eq(b &+ a)
  end
end
```

`check` runs the block on 100 test cases. The property fails if the block
raises an error, such as a failed expectation, or if it returns `false`. The
value of an expectation at the end of the block does not count, so a block can
end with `flag.should be_false`. A property can also be one condition:

```crystal
it "repeats a string" do
  check text: String, count: 0..5 do
    (text * count).size == text.size * count
  end
end
```

If the first argument is a description, `check` is an example of its own, and
needs no `it`:

```crystal
check "repeats a string", text: String, count: 0..5 do
  (text * count).size == text.size * count
end
```

The description can contain `#{}`, so a loop can make one check for each
element of a list:

```crystal
[2, 8, 16, 36].each do |base|
  check "parses what it prints in base #{base}", number: Int64 do
    number.to_s(base).to_i64(base).should eq(number)
  end
end
```

Three rules for the block:

- **A name is a value, not a variable.** `list = list.sort` and `count += 1` do
  not compile, because Crystal reads the block before `check` gives the names
  their meaning. Give the changed value a new name: `sorted = list.sort`. A
  keyword of Crystal, such as `in` or `out`, cannot be a name.
- **`next` ends a test case, and the test case passes.** `return` does not
  compile in the block.
- **The value of your own method counts.** If the block ends with a call of a
  method that returns `false`, the property fails, also if that method ends
  with an expectation that passed. The report shows the call. Give such a
  method the return type `Nil`.

### Patterns

Each name has a pattern, which says what values to generate:

| Pattern             | Examples                                  |
| ------------------- | ----------------------------------------- |
| a type              | `Int32`, `String?`, `Hash(String, Bool)`  |
| a range             | `1..6`, `10..`, `0.0...1.0`, `'a'..'z'`   |
| a generator         | `Gen.array(1..6, size: 2)`                |
| a tuple of patterns | `{String, 1..6}`, `{x: Float64, y: 0..9}` |

A pattern can use the values before it:

```crystal
check "finds each element", list: Array(Int32), index: 0...list.size do
  list.includes?(list[index])
end
```

If a range is empty, as it is here for an empty list, Proba discards the test
case and makes a new one.

A range of up to 255 integers gives each integer the same probability. From a
larger range, Proba takes the limits and the numbers near zero more frequently,
because most bugs occur there.

A range of floats gives each of its two limits in one of eight test cases.
Most other values are spread evenly between the limits: 85 % of the values of
`1e-12..4.0` are above 0.1, and almost none is between the lower limit and
0.000001. To get each magnitude, draw the exponent:

```crystal
width = Gen.for(-40.0..2.0).map { |exponent| 2.0 ** exponent }
```

### Types

Proba generates `Nil`, `Bool`, the integers up to 64 bits, the floats, `Char`,
`String`, enums, `Array`, `Set`, `Hash`, `Slice`, `Tuple`, `NamedTuple`, and
unions of these types. The values include those that find the most bugs: the
limits of an integer type, infinity and NaN, the empty string, control
characters, and characters outside ASCII. A `String` is always valid UTF-8. For
text that is not, take `Bytes` and build the string with `String.new(bytes)`.

Proba also builds your own types. A struct or a class needs a public `new`
that takes one argument for each instance variable, with the same name. Each
`record` has one:

```crystal
record Point, x : Int32, y : Int32 do
  def +(other : Point) : Point
    Point.new(x &+ other.x, y &+ other.y)
  end
end

check "adds points in any order", a: Point, b: Point do
  (a + b).should eq(b + a)
end
```

For an abstract type or a module, Proba generates the subtypes that are not
abstract. A class that is not abstract is built as itself, also if it has
subclasses. A type can also contain itself, as the nodes of a tree do.

A union of records is a set of commands, and an array of commands is a random
program. This example tests a `Deque` against a simple model:

```crystal
record Push, value : Int32
record Pop

check "is a stack", commands: Array(Push | Pop) do
  deque = Deque(Int32).new
  model = [] of Int32
  commands.each do |command|
    case command
    in Push
      deque.push(command.value)
      model.push(command.value)
    in Pop
      deque.pop?.should eq(model.pop?)
    end
  end
end
```

As a pattern of its own, `Push | Pop` generates only these two types. Inside
another type, Crystal replaces a union of types that have a common parent by
the parent: if `Push`, `Pop` and `Clear` are subtypes of `Command`, then
`Array(Push | Pop)` is `Array(Command)` and contains each of the three. To
generate only two of them, write `Gen.array(Gen.one_of(Push, Pop))`.

For a type that Proba cannot build, define the generator. The same method
replaces the generator that Proba has for a type:

```crystal
def Gen.for(type : Time.class)
  Gen.for(0_i64..4_102_444_800_i64).map { |seconds| Time.unix(seconds) }
end

record Event, name : String, time : Time

check "keeps the order of its events", events: Array(Event) do
  events.sort_by(&.time).map(&.time).should eq(events.map(&.time).sort!)
end
```

If only some instance variables of a type have a rule, give a pattern for
them. Proba generates the other ones from their types:

```crystal
enum Currency
  EUR
  USD
  JPY
end

record Money, units : Int64, currency : Currency

def Gen.for(type : Money.class)
  Gen.for(Money, units: -1_000_000_i64..1_000_000_i64)
end
```

`def Gen.for` gives a type one generator for all checks. If one check needs
other values of the type, keep their generator in a constant, or return it from
a method, and use it as the pattern:

```crystal
SMALL = Gen.for(Money, units: 0_i64..99_i64)

check "has two digits at most", money: SMALL do
  money.units.to_s.size.should be <= 2
end
```

### Generators

A generator makes the values that a type or a range cannot describe:

| Generator                                   | Values                                    |
| ------------------------------------------- | ----------------------------------------- |
| `Gen.for(pattern)`                          | the values of a pattern                   |
| `Gen.for(Point, y: 0..9)`                   | a type, built from the given patterns     |
| `gen.map { \|value\| ... }`                 | the results of the block                  |
| `gen.select { \|value\| ... }`              | the values that the block accepts         |
| `gen.reject { \|value\| ... }`              | the values that the block does not accept |
| `Gen.array(pattern, size: 1..5)`            | arrays                                    |
| `Gen.slice(UInt8, size: 16)`                | slices, such as `Bytes`                   |
| `Gen.set(pattern, size: 6)`                 | sets of different values                  |
| `Gen.hash(keys, values, size: ..3)`         | hashes                                    |
| `Gen.string('a'..'z', size: 3..)`           | strings of the given characters           |
| `Gen.one_of(Nil, Int32, 0.0..1.0)`          | the values of one of the patterns         |
| `Gen.element_of(%w[north east south west])` | the elements of a collection              |
| `Gen.shuffled(%w[north east south west])`   | the elements of a collection in any order |
| `Gen.just(42)`                              | one value                                 |
| `Gen.new { \|source\| ... }`                | what the block builds                     |

`size` is a number or a range. Without it, a collection has 0 to 100 elements,
and about 10 on average. A collection inside a collection gets half as many.
Proba gives up on a test case that needs more than 65536 random choices, which
an array of 70,000 numbers does.

Put the simplest pattern of `one_of` first, because a failure shrinks to it.
`one_of` has no weights. To make a pattern more frequent, give it more than one
time: `Gen.one_of(Char, Char, Char, Gen.element_of(HIDDEN))` takes one of four
characters from `HIDDEN`.

```crystal
word = Gen.string('a'..'z', size: 1..)

check "splits a sentence into its words", words: Gen.array(word, size: 1..) do
  words.join(' ').split.should eq(words)
end
```

The block of `Gen.new` draws values from a source, and can use each value to
decide what to draw next:

```crystal
# Generates a list and one of its elements.
element_in_list = Gen.new do |source|
  list = source.draw(Gen.array(Int32, size: 1..))
  {list, source.draw(Gen.element_of(list))}
end

check "finds an element in its list", pair: element_in_list do
  list, element = pair
  list.index(element).should_not be_nil
end
```

`sample` returns some values of a generator, so you can see what it makes:

```crystal
Gen.set(1..49, size: 6).sample(2) # => [Set{24, 3, 41, 7, 30, 12}, Set{9, 2, 44, 1, 17, 38}]
```

### Assumptions

`assume` discards a test case that the property does not apply to:

```crystal
check "has a smaller and a larger number", a: Int64, b: Int64 do
  assume a != b
  Math.min(a, b).should be < Math.max(a, b)
end
```

A pattern that generates only the correct values is better than `assume`,
because no test case is lost: prefer `b: 1..` to `assume b > 0`. If Proba must
discard 1000 test cases in sequence, the check fails.

### Coverage

A check that passes says nothing about a case that its values never have.
`cover` names a case that the check must test:

```crystal
check "finds what a full search finds", sorted: Gen.array(Int8).map(&.sort), target: Int8 do
  cover sorted.includes?(target)
  found = sorted.bsearch { |element| element >= target }
  found.should eq(sorted.find { |element| element >= target })
end
```

If the condition is true in no test case, the check fails, also if each test
case passed:

```
Not covered in 100 tests (PROBA_SEED=2820518554):

  sorted.includes?(target)
```

Then change the patterns so that they make the case, or give the check more
`tests`. The seed is random, so a rare case is missing in some runs and not in
others: a case that 1 of 50 test cases has is missing from 100 test cases in 1
of 8 runs. To see how frequent a case is, count it in a sample:

```crystal
pairs = Gen.for({Gen.array(Int8).map(&.sort), Int8}).sample(10_000)
pairs.count { |(sorted, target)| sorted.includes?(target) } # => 1740
```

`cover` also counts in a method that the block calls. A test case that `assume`
discards does not count. A `cover` that no test case comes to cannot fail the
check, so do not put it in a branch that can stay unused.

### Reports

A report shows the simplest values that Proba found for the failure: short
collections, numbers near zero, and simple characters. The values of `map`,
`select` and `Gen.new` shrink too, and they stay correct values of their
generator. For example, an even number from `Gen.for(0..500).map { |x| x * 2 }`
shrinks only to even numbers. Proba shrinks for 5000 runs of the block at
most, and for 10 seconds at most. Thus the report of a large test case or of a
slow property can show values that are not the simplest.

A report shows each value with `inspect`. Numbers, strings, tuples and
collections of them print as code that you can copy into a test. An object of a
class prints as `#<Scene:0x73a0478a82a0 @width=3, ...>`. So generate plain
data, and build your objects from it in the block.

If the block returned `false`, the report shows how the block ends:

```
The block returned false. It ends with `set.add?(x)`.
```

The report also shows a seed. To run the same test cases again, set the seed.
A failure at a test above the default of 100 also needs that many tests:

```sh
PROBA_SEED=1468520576 crystal spec
PROBA_SEED=1468520576 PROBA_TESTS=20000 crystal spec
```

### Settings

| Setting                       | One check    | All checks          | Environment       | Default            |
| ----------------------------- | ------------ | ------------------- | ----------------- | ------------------ |
| the number of test cases      | `tests: 500` | `Proba.tests = 500` | `PROBA_TESTS=500` | 100                |
| the largest number of threads | `threads: 1` | `Proba.threads = 1` | `PROBA_THREADS=1` | the number of CPUs |
| the seed                      |              | `Proba.seed = 42`   | `PROBA_SEED=42`   | random             |

```crystal
check "sorts large inputs", list: Array(Int32), tests: 500 do
  list.sort.size.should eq(list.size)
end
```

`tests:` is an exact number, and `PROBA_TESTS` does not change such a check. If
the number must follow `PROBA_TESTS`, compute it from `Proba.tests`: `tests:
Proba.tests // 10` for a slow check, or `tests: Math.max(50_000, Proba.tests)`
for a check that needs at least 50,000 test cases.

### Deep runs

100 test cases find most errors in a few milliseconds. They do not find a case
that 1 of 10,000 test cases has. So run more test cases from time to time, for
example before a release or in a CI job of its own:

```sh
PROBA_TESTS=100000 crystal spec --release
```

A spec file is also a program. Build it one time, and then run it with other
settings as often as necessary:

```sh
crystal build --release spec/parser_spec.cr -o parser_spec
PROBA_TESTS=1000000 ./parser_spec
```

The number of the test in a report shows how rare a failure is: "Falsified at
test 93293" is a case that 100 test cases do not find. A property that is only
probable, or a tolerance that is only a guess, also fails in a deep run. See
[What to check](#what-to-check).

### Threads

A check starts on one thread. If it runs longer than a few milliseconds, Proba
adds threads, up to the number of CPUs, as long as they make the check faster.
Proba uses the execution contexts of Crystal for this, and your code needs no
change.

- The same seed gives the same report with each number of threads.
- A block that uses a local variable from outside the block always runs on
  one thread.
- A block that changes other shared state, such as a class variable or a
  file, must run on one thread. Use `threads: 1` for the check, or
  `Proba.threads = 1` for all checks. The same applies to a block that only
  reads an object, if the object is not safe for more than one thread.
- A value that is built at its first use, such as `class_getter world : World
  { World.load }`, is shared state too: each thread that finds it empty builds
  it. Build it before the checks, for example in `before_all`.
- If a failure does not occur again with the same seed, look for shared state.
  Proba says so, if it sees it: "The check failed at test 12, and then passed
  with the same values."

Measured with Crystal 1.22.3 on 32 virtual CPUs: 20 million test cases of
`check(a: Int32, b: Int32) { a &+ b == b &+ a }` take 0.49 seconds on one
thread and 0.055 seconds on all threads. A block that allocates much memory
gains little from more threads, because all threads share one garbage
collector.

### What to check

Most properties have one of these forms:

| Form                       | Example                                                          |
| -------------------------- | ---------------------------------------------------------------- |
| a round trip               | `Point.from_json(point.to_json).should eq(point)`                |
| a second way to the result | a fast search and a slow one, your parser and another program    |
| a law                      | `(a + b).should eq(b + a)`                                       |
| an invariant of the result | `list.sort.each_cons_pair { \|a, b\| a.should be <= b }`         |
| no other error             | a parser returns a value or raises `ParseError`, for each input  |
| a model                    | a queue with a ring buffer does what a `Deque` does              |

These rules come from the use of Proba in larger programs:

- **A property must hold for each test case.** "About half of the bits of the
  hash change" is true for most values and false for some. Such a check passes
  100 test cases and fails in a deep run. A statement about many values is a
  count over a fixed list of values, in an `it`.
- **A tolerance is a claim.** `be_close(expected, 1e-9)` says that no value has
  a larger error. A deep run tests the claim. To see the largest error, measure
  it over a sample: `gen.sample(100_000).max_of { |value| error(value) }`.
- **Make the edge cases probable.** Two random floats are almost never equal,
  and three random points are almost never on one line. If such a case is
  important, draw from few values: `Gen.for(-16..144).map { |n| n / 8 }` gives
  coordinates on a grid, where points meet. `cover` then makes sure that the
  case occurs.
- **Time can be a property.** One slow test case between many fast ones is
  hard to see. `Time.measure { parse(text) }.should be < 1.second` fails for
  it, and the report shows the simplest text that is slow.
- **A block that does not end gives no report.** To find its values, give the
  check `threads: 1`, print the values at the start of the block, and read the
  last line.

### Without `spec`

`check` also works in a program that does not use `spec`. Then a failed check
raises `Proba::Failed`, and the message is the report:

```crystal
require "proba"

# Returns the middle of *low* and *high*.
def midpoint(low : Int32, high : Int32) : Int32
  (low + high) // 2
end

begin
  Proba.check low: 0.., high: low.. do
    low <= midpoint(low, high) <= high
  end
rescue error : Proba::Failed
  abort error.message
end
```

```
Falsified at test 3 (PROBA_SEED=2158084857):

  low = 1
  high = 2147483647

Arithmetic overflow (OverflowError)
  from midpoint.cr:5:8 in 'midpoint'
  from midpoint.cr:10:12 in '->'
```

The directory `examples` has longer examples: a queue that is tested against a
model, a JSON round trip, and a simplifier for arithmetic expressions.

## Development

| Tests      | Folder     | Command              |
| ---------- | ---------- | -------------------- |
| Fast tests | `spec`     | `make test`          |
| All tests  | `spec`     | `make test-all`      |
| Examples   | `examples` | `make test-examples` |

The slow tests have the tag `slow`. Most of them compile small programs,
because they test what the compiler reports, or how a program without `spec`
behaves. The fast tests skip them.

Before a commit, run the format check and the linter (Ameba). The linter
needs `shards install` one time:

```
make format-check
make linter
```

`make format-apply` and `make linter-fix` correct what they can.

## Contributing

1. Fork it (<https://github.com/philipp-classen/proba.cr/fork>)
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create a new Pull Request

## Contributors

- [Philipp Claßen](https://github.com/philipp-classen) - creator and maintainer
