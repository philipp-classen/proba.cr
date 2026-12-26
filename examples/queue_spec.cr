require "spec"
require "../src/proba"

include Proba

# A queue of at most `capacity` elements in a ring buffer.
private class RingQueue(T)
  getter size = 0

  def initialize(@capacity : Int32)
    @buffer = Array(T?).new(@capacity, nil)
    @head = 0
  end

  def push(value : T) : Bool
    return false if size == @capacity
    @buffer[(@head + size) % @capacity] = value
    @size += 1
    true
  end

  def shift : T?
    return if size == 0
    value = @buffer[@head]
    @head = (@head + 1) % @capacity
    @size -= 1
    value
  end
end

# The operations of the queue. Proba builds each record from its fields, so
# an `Array(Command)` is a random program for the queue.
private record Push, value : Int32
private record Shift

private alias Command = Push | Shift

describe RingQueue do
  check "behaves like a Deque with a limit", capacity: 1..4, commands: Array(Command) do
    queue = RingQueue(Int32).new(capacity)
    model = Deque(Int32).new
    commands.each do |command|
      case command
      in Push
        # The limit is the part of the queue that a `Deque` does not have,
        # so some test cases must push to a full queue.
        cover model.size == capacity
        accepted = queue.push(command.value)
        accepted.should eq(model.size < capacity)
        model.push(command.value) if accepted
      in Shift
        queue.shift.should eq(model.shift?)
      end
      queue.size.should eq(model.size)
    end
  end
end
