module Proba
  # Maps each non-negative `Float64` to two integer codes, and back: one code
  # for its integer part, and one for its fraction. A smaller code is a simpler
  # number, so the shrinker reduces each part separately: a float goes to the
  # smallest integer part that fails, and then to a fraction of few binary
  # digits, such as 0.5.
  private module FloatCode
    # From this number up, each float is an integer, and a float cannot
    # represent each integer. The code of such a float holds its IEEE 754
    # bits, moved down so that the codes have no gap at `LIMIT`. NaN has such
    # a code too, because `float < LIMIT` is false for NaN.
    LIMIT = 1_u64 << 53
    SHIFT = LIMIT.to_f.unsafe_as(UInt64) - LIMIT

    MANTISSA = (1_u64 << 52) - 1

    # The largest codes: the NaN that has all mantissa bits set, and the
    # fraction that has all mantissa bits set and the smallest exponent.
    MAX_WHOLE    = (UInt64::MAX >> 1) - SHIFT
    MAX_FRACTION = ((MANTISSA << 10) | 1022) + 1

    # Returns the code of the integer part of *float*, which must not have its
    # sign bit set.
    def self.whole(float : Float64) : UInt64
      float < LIMIT ? float.to_u64 : float.unsafe_as(UInt64) - SHIFT
    end

    # Returns the code of the fraction of *float*: 0 for no fraction. Any other
    # code holds the bits of the fraction, with the mantissa reversed and in
    # front of the exponent. Thus the code is small if the fraction has few
    # binary digits, and then if it is near 1: 0.5 has the code 1, and 0.25
    # has the code 2.
    def self.fraction(float : Float64) : UInt64
      return 0_u64 unless float < LIMIT && float != float.trunc
      bits = (float - float.trunc).unsafe_as(UInt64)
      ((reverse(bits & MANTISSA) << 10) | (1022_u64 - (bits >> 52))) + 1
    end

    # Returns the float that has the two codes.
    def self.decode(whole : UInt64, fraction : UInt64) : Float64
      return (whole + SHIFT).unsafe_as(Float64) if whole >= LIMIT
      return whole.to_f if fraction == 0
      code = fraction - 1
      # `fraction` returns no code whose 10 low bits are 1023, but the
      # shrinker can make one. Without the limit, the subtraction raises
      # `OverflowError` for it.
      exponent = 1022_u64 - Math.min(code & 1023, 1022_u64)
      whole.to_f + ((exponent << 52) | reverse(code >> 10)).unsafe_as(Float64)
    end

    private def self.reverse(mantissa : UInt64) : UInt64
      mantissa.bit_reverse >> 12
    end
  end
end
