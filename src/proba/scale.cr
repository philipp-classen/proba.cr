module Proba
  # Chooses the number of workers for each round of a check.
  #
  # A check starts with one worker. After a round that is long enough to
  # measure, the next round gets two times the workers. If two rounds with
  # more workers are not faster, the number goes back to the smaller one and
  # stays there.
  private class Scale
    # Two rounds are compared only if each worker ran this long on average. A
    # shorter time is mostly noise, and a check that ends sooner is not worth
    # the start of a thread.
    ROUND = 2.milliseconds

    # A larger number of workers stays only if a round is at least this many
    # times as fast as a round with the smaller number.
    GAIN = 1.1

    # The number of workers for the next round.
    getter workers = 1

    # The number of workers before the last increase, and the speeds of a
    # round with that number.
    @fewer = 1
    @slower = {0.0, 0.0}
    @retried = false

    def initialize(@limit : Int32)
      @growing = @limit > 1
    end

    # Takes the result of a round: the number of its tests, the total time
    # that the workers ran, and the number of choices that the tests made.
    def adapt(tests : Int64, busy : Time::Span, choices : Int64) : Nil
      # One test for each worker does not show how fast the workers are.
      return unless @growing && busy >= ROUND * @workers && tests >= @workers * 2
      seconds = busy.total_seconds / @workers
      # A round of large tests runs few tests in a second, also when the
      # workers are fast. Large tests make many choices, so the choices in a
      # second show the speed of such a round.
      speeds = {tests / seconds, choices / seconds}
      # The Boehm GC allocates under a global lock. Workers that allocate most
      # of the time wait for each other, and then more workers make a check
      # slower. So a larger number of workers stays only if it is faster.
      if @workers > 1 && speeds[0] < GAIN * @slower[0] && speeds[1] < GAIN * @slower[1]
        # A round of large tests is slow with each number of workers, so one
        # slow round proves nothing. The number goes back after two of them.
        if @retried
          @workers = @fewer
          @growing = false
        end
        @retried = true
      elsif @workers == @limit
        @growing = false
      else
        @slower = speeds
        @fewer = @workers
        @workers = Math.min(@workers * 2, @limit)
        @retried = false
      end
    end
  end
end
