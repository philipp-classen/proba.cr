require "spec"
require "../src/proba"

include Proba

# An arithmetic expression. Proba generates the subtypes of an abstract type,
# also when a subtype contains the type again.
private abstract class Expr
end

private class Num < Expr
  getter value : Int64

  def initialize(@value : Int64)
  end

  def_equals value

  def inspect(io : IO) : Nil
    io << value
  end
end

private class Add < Expr
  getter left : Expr
  getter right : Expr

  def initialize(@left : Expr, @right : Expr)
  end

  def_equals left, right

  def inspect(io : IO) : Nil
    io << '(' << left.inspect << " + " << right.inspect << ')'
  end
end

private class Mul < Expr
  getter left : Expr
  getter right : Expr

  def initialize(@left : Expr, @right : Expr)
  end

  def_equals left, right

  def inspect(io : IO) : Nil
    io << '(' << left.inspect << " * " << right.inspect << ')'
  end
end

private def evaluate(expr : Expr) : Int64
  case expr
  when Num then expr.value
  when Add then evaluate(expr.left) &+ evaluate(expr.right)
  when Mul then evaluate(expr.left) &* evaluate(expr.right)
  else          raise "No such expression: #{expr.inspect}"
  end
end

# Removes the operations that need no calculation: `x + 0` and `x * 1` are
# `x`, and `x * 0` is `0`.
private def simplify(expr : Expr) : Expr
  case expr
  when Add
    left, right = simplify(expr.left), simplify(expr.right)
    return right if left == Num.new(0)
    return left if right == Num.new(0)
    Add.new(left, right)
  when Mul
    left, right = simplify(expr.left), simplify(expr.right)
    return Num.new(0) if left == Num.new(0) || right == Num.new(0)
    return right if left == Num.new(1)
    return left if right == Num.new(1)
    Mul.new(left, right)
  else expr
  end
end

private def size(expr : Expr) : Int32
  case expr
  when Add then 1 + size(expr.left) + size(expr.right)
  when Mul then 1 + size(expr.left) + size(expr.right)
  else          1
  end
end

describe "simplify" do
  check "keeps the value", expr: Expr do
    evaluate(simplify(expr)).should eq(evaluate(expr))
  end

  check "does not make an expression longer", expr: Expr do
    size(simplify(expr)).should be <= size(expr)
  end

  check "has nothing left to do after one pass", expr: Expr do
    simplify(simplify(expr)).should eq(simplify(expr))
  end
end
