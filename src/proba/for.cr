# `Proba::Gen.for` gets the types in a union, and the subtypes of an abstract
# type, from the two methods below. A macro can also list these types, but
# only by their names, and the name of a private type of another file has no
# meaning in this file.

# :nodoc:
#
# Returns the types of this union as a tuple type.
def Union.proba_types
  Tuple(*T)
end

# :nodoc:
class Object
  # :nodoc:
  #
  # Returns this value in a `Proba::Exact`.
  #
  # The compiler builds a method that uses `@type` one time for each subtype
  # of the receiver. Thus, if the receiver has an abstract type, the type of
  # the call is a union of one `Proba::Exact` for each subtype that has values.
  def proba_exact
    {% if @type.abstract? %}
      raise "An abstract type has no values of its own."
    {% else %}
      ::Proba::Exact.new(self)
    {% end %}
  end
end

module Proba
  # :nodoc:
  #
  # A value of a subtype of an abstract type. The compiler merges a union of
  # subtypes into their parent type, and a union of tuples into one tuple of
  # unions. It does not merge a union of `Exact`, so each subtype stays a
  # separate choice.
  record Exact(T), value : T do
    # Returns the class `T` itself.
    #
    # A variable of a class that has subclasses has the type "this class or
    # a subclass". The compiler does not show the constructors of the class
    # for that type, so `Gen.for` cannot build it. A type argument is always
    # the class itself.
    def self.type : T.class
      T
    end
  end

  struct Gen(T)
    # The ASCII characters, the simplest first: lowercase letters, uppercase
    # letters, digits, other printable characters, control characters.
    private ASCII = (0..127).map(&.chr).sort_by! do |char|
      rank = case char
             when .ascii_lowercase? then 0
             when .ascii_uppercase? then 1
             when .ascii_number?    then 2
             when .printable?       then 3
             else                        4
             end
      {rank, char}
    end

    private LAST_CHAR = Source.position(Char::MAX).to_u64

    # `Gen.for` looks this many levels deep into the types of a union, to
    # find the types that have a finite value. The types of a union that
    # needs more levels keep their order.
    private PASSES = 100

    # Returns the generator for a type.
    #
    # The supported types are `Nil`, `Bool`, `Char`, `String`, the integers up
    # to 64 bits, the floats, the enums, `Array`, `Set`, `Hash`, `Slice`,
    # `Tuple`, `NamedTuple`, and the unions of supported types.
    #
    # An integer generator includes the limits of the type. A float generator
    # includes infinity and NaN. A string generator includes control
    # characters and characters outside ASCII.
    #
    # Any other class or struct is built with `new`, if a public `new` takes
    # one argument for each instance variable, with the same name. A `record`
    # is such a type. An abstract type or a module generates its subtypes
    # that are not abstract. A class that is not abstract generates only
    # itself, also if it has subclasses.
    #
    # A type can contain itself, as the nodes of a tree do, if a value can
    # end: a node with `next : Node?` has finite values, and a node with
    # `next : Node` has none.
    #
    # ```
    # record Point, x : Int32, y : Int32
    #
    # Gen.for(Point).sample(1) # => [Point(@x=3, @y=-12)]
    # ```
    #
    # To generate a type in a different way, add an overload:
    #
    # ```
    # def Proba::Gen.for(type : Point.class)
    #   Gen.for({0..9, 0..9}).map { |x, y| Point.new(x, y) }
    # end
    # ```
    def self.for(type : U.class) : Gen(U) forall U
      # The type of a variable is not always a class itself. See `Exact.type`.
      derive(Exact(U).type)
    end

    # Returns a generator that builds *type* with `new`, and that draws the
    # given instance variables from the given patterns. Each other instance
    # variable gets a value of its type.
    #
    # Use it for a type that has rules for some of its values. The overload
    # of `for` for the type itself is not used, so the overload can call
    # this method:
    #
    # ```
    # record Point, x : Int32, y : Int32
    #
    # Gen.for(Point, y: 0..9).sample(1) # => [Point(@x=-52, @y=3)]
    #
    # # Gives such a point to each check that has the pattern `Point`.
    # def Proba::Gen.for(type : Point.class)
    #   Gen.for(Point, y: 0..9)
    # end
    # ```
    def self.for(type : U.class, **fields) : Gen(U) forall U
      build(Exact(U).type, fields)
    end

    # Returns the generator that `for` documents.
    private def self.derive(type : U.class) : Gen(U) forall U
      # A block that captures no variable needs no memory. `Source#draw` calls
      # this method for each value of a type, so each block below draws its
      # parts from types and constants only. `typeof` does not evaluate its
      # argument, so no block reads the null pointer.
      {% if U.abstract? || U.module? %}
        {% if (U.module? ? U.includers : U.all_subclasses.reject(&.abstract?)).empty? %}
          {% raise "No generator for #{U}, because it has no subtypes." %}
        {% end %}
        Gen(U).new { |source| source.draw(typeof(Pointer(U).null.value.proba_exact)).value }
      {% elsif U.union? %}
        {%
          # The types in a value of each type that a value of `U` can contain.
          # A union, an abstract type and a module contain one of these types.
          # Any other type contains all of them.
          parts = {} of TypeNode => ArrayLiteral(TypeNode)
          found = [U]
          (0...PASSES).each do
            types = found
            found = [] of TypeNode
            types.each do |type|
              unless parts[type]
                parts[type] = if type.union?
                                type.union_types
                              elsif type.module?
                                type.includers
                              elsif type.abstract?
                                type.all_subclasses.reject(&.abstract?)
                              elsif type < Tuple
                                type.type_vars
                              elsif type < NamedTuple
                                type.keys.map { |key| type[key] }
                              else
                                type.instance_vars.map(&.type)
                              end
                found = found + parts[type]
              end
            end
          end
          # The height of each type that has a finite value: 0 if the value
          # contains no other value, and if not, 1 more than the types that
          # the value needs. Pass *n* finds the types of height *n*, because
          # it uses only the heights from the passes before it.
          heights = {} of TypeNode => NumberLiteral
          open = parts.keys
          (0...PASSES).each do |pass|
            open.select do |type|
              one = type.union? || type.abstract? || type.module?
              one ? parts[type].any? { |part| heights[part] } : parts[type].all? { |part| heights[part] }
            end.each { |type| heights[type] = pass }
            open = open.reject { |type| heights[type] }
          end
          # `Source#pick` takes the first type when a test case must not
          # grow. The type of the lowest height needs only types of a lower
          # height, so its value is finite. `nil` is the simplest value.
          count = U.union_types.size
          order = (0...count).to_a.sort_by do |index|
            type = U.union_types[index]
            type == Nil ? -1 : (heights[type] || PASSES) * count + index
          end
        %}
        Gen(U).new do |source|
          types = members(U)
          source.one_of({ {{ order.map { |index| "types[#{index}]".id }.splat }} })
        end
      {% elsif U < Int::Primitive && U != Int128 && U != UInt128 %}
        Gen(U).new(&.draw(U::MIN..U::MAX))
      {% elsif U < Enum && U.annotation(Flags) %}
        # The mask is for an enum that has gaps between its flags.
        Gen(U).new { |source| U.new(source.draw(U::None.value..U::All.value) & U::All.value) }
      {% elsif U < Enum %}
        {% constants = U.constants.map { |constant| "U::#{constant}".id } %}
        Gen(U).new { |source| { {{ constants.splat }} }[source.choose({{ constants.size - 1 }}_u64)] }
      {% elsif U < Tuple || U < NamedTuple %}
        Gen(U).new(&.draw(members(U)))
      {% else %}
        build(type, NamedTuple.new)
      {% end %}
    end

    # Returns the generator that builds `U` with `new`. An instance variable
    # that has a pattern in *fields* is drawn from that pattern, and each
    # other one from its type.
    private def self.build(type : U.class, fields : F) : Gen(U) forall U, F
      {% begin %}
        {% names = U.instance_vars.map(&.name.stringify).sort %}
        {% given = F.keys.map(&.stringify) %}
        {% constructors = U.class.all_methods.select { |method| method.name == "new" && method.visibility == :public } %}
        # The instance variables of a number are not its value: those of a
        # `BigInt` point to memory of another library.
        {% unless !(U < Number) && constructors.any? { |method| method.args.map(&.name.stringify).sort == names } %}
          {% if given.empty? %}
            {% raise "No generator for #{U}. Define `def Proba::Gen.for(type : #{U}.class)`." %}
          {% else %}
            {% raise "`Gen.for` takes a pattern for an instance variable only if `new` builds the type " \
                     "from its instance variables. #{U} is not such a type." %}
          {% end %}
        {% end %}
        {% for name in given %}
          {% unless names.includes?(name) %}
            {% others = names.map { |other| "`#{other.id}`" }.join(", ") %}
            {% raise "#{U} has no instance variable `#{name.id}`. It has #{others.id}." %}
          {% end %}
        {% end %}
        # The block uses *fields* only for a name that it has. So the block
        # of a type without given patterns captures no variable.
        Gen(U).new do |source|
          U.new(
            {% for name in names %}
              {% if given.includes?(name) %}
                {{ name.id }}: source.draw(fields[{{ name.id.symbolize }}]),
              {% else %}
                {{ name.id }}: source.draw(typeof(U.allocate.@{{ name.id }})),
              {% end %}
            {% end %}
          )
        end
      {% end %}
    end

    # Returns the types in a union or in a tuple type, in a tuple. Returns a
    # named tuple for a named tuple type.
    private def self.members(type : U.class) forall U
      {% if U.union? %}
        # A recursive alias of a union is not a `Union`, but `itself` returns
        # a value of the union.
        members(typeof(Pointer(U).null.value.itself).proba_types)
      {% elsif U < NamedTuple %}
        ::NamedTuple.new({% for key in U.keys %} {{ key.stringify }}: typeof(Pointer(U).null.value[{{ key.symbolize }}]), {% end %})
      {% else %}
        ::Tuple.new({% for index in 0...U.size %} typeof(Pointer(U).null.value[{{ index }}]), {% end %})
      {% end %}
    end

    # :nodoc:
    def self.for(type : Nil.class) : Gen(Nil)
      Gen(Nil).new { |_source| nil }
    end

    # :nodoc:
    def self.for(type : Bool.class) : Gen(Bool)
      Gen(Bool).new { |source| source.choose(1) == 1 }
    end

    # :nodoc:
    def self.for(type : Char.class) : Gen(Char)
      Gen(Char).new do |source|
        position = source.choose(LAST_CHAR) do |random|
          # The limits are the last printable ASCII character, the last ASCII
          # character, and the last character of 2 bytes in UTF-8.
          limit = case random.rand(8)
                  when 0..4 then 94_u64
                  when 5    then 127_u64
                  when 6    then 0x7FF_u64
                  else           LAST_CHAR
                  end
          random.rand(0_u64..limit)
        end
        position < 128 ? ASCII[position] : Source.char_at(position)
      end
    end

    # :nodoc:
    def self.for(type : String.class) : Gen(String)
      Gen(String).new(&.array(Char, 0, nil).join)
    end

    # :nodoc:
    def self.for(type : Float32.class) : Gen(Float32)
      Gen(Float32).new(&.float(Float32))
    end

    # :nodoc:
    def self.for(type : Float64.class) : Gen(Float64)
      Gen(Float64).new(&.float(Float64))
    end

    # :nodoc:
    def self.for(type : Array(U).class) : Gen(Array(U)) forall U
      Gen(Array(U)).new(&.array(U, 0, nil))
    end

    # :nodoc:
    def self.for(type : Set(U).class) : Gen(Set(U)) forall U
      Gen(Set(U)).new(&.array(U, 0, nil).to_set)
    end

    # :nodoc:
    def self.for(type : Hash(K, V).class) : Gen(Hash(K, V)) forall K, V
      Gen(Hash(K, V)).new(&.array({K, V}, 0, nil).to_h)
    end

    # :nodoc:
    def self.for(type : Slice(U).class) : Gen(Slice(U)) forall U
      Gen(Slice(U)).new(&.slice(U, 0, nil))
    end
  end
end
