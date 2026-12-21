defmodule Yecc.Arith do
  use Yecc

  nonterminals e
  terminals plus(minus(times(pow(int(lparen(rparen))))))
  root e

  left plus(10)
  left minus(10)
  left times(20)
  right pow(30)

  e
  ~> e plus(e) do
    {:plus, @1, @3}
  end

  e
  ~> e minus(e) do
    {:minus, @1, @3}
  end

  e
  ~> e times(e) do
    {:times, @1, @3}
  end

  e
  ~> e pow(e) do
    {:pow, @1, @3}
  end

  e
  ~> lparen e(rparen) do
    @2
  end

  e
  ~> int do
    elem(@1, 2)
  end
end

defmodule Yecc.Lists do
  use Yecc, file: "fixtures/list_grammar.exs"
end

defmodule Yecc.Optional do
  use Yecc

  nonterminals s(opt)
  terminals a(b)
  root s

  s
  ~> opt a(b) do
    {@1, :done}
  end

  opt
  ~> __empty__ do
    :none
  end

  opt
  ~> b do
    :some
  end
end

defmodule Yecc.NonAssoc do
  use Yecc

  nonterminals e
  terminals eq(int)
  root e

  nonassoc eq(10)

  e
  ~> e eq(e) do
    {:eq, @1, @3}
  end

  e
  ~> int do
    elem(@1, 2)
  end
end

defmodule Yecc.Failing do
  use Yecc

  nonterminals s
  terminals x(bad)
  root s

  s
  ~> x do
    @1
  end

  s
  ~> bad do
    return_error(elem(@1, 1), "bad token")
  end
end

defmodule Yecc.Ambiguous do
  use Yecc

  nonterminals e
  terminals plus(int)
  expect(1)
  root e

  e
  ~> e plus(e) do
    {:plus, @1, @3}
  end

  e
  ~> int do
    elem(@1, 2)
  end
end

defmodule YeccTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  defp int(n), do: {:int, 1, n}
  defp tok(category), do: {category, 1}

  describe "precedence and associativity" do
    test "higher precedence binds tighter" do
      tokens = [int(1), tok(:plus), int(2), tok(:times), int(3)]
      assert Yecc.Arith.parse(tokens) == {:ok, {:plus, 1, {:times, 2, 3}}}

      tokens = [int(1), tok(:times), int(2), tok(:plus), int(3)]
      assert Yecc.Arith.parse(tokens) == {:ok, {:plus, {:times, 1, 2}, 3}}
    end

    test "left associativity" do
      tokens = [int(1), tok(:minus), int(2), tok(:minus), int(3)]
      assert Yecc.Arith.parse(tokens) == {:ok, {:minus, {:minus, 1, 2}, 3}}
    end

    test "right associativity" do
      tokens = [int(2), tok(:pow), int(3), tok(:pow), int(4)]
      assert Yecc.Arith.parse(tokens) == {:ok, {:pow, 2, {:pow, 3, 4}}}
    end

    test "parentheses override precedence" do
      tokens = [tok(:lparen), int(1), tok(:plus), int(2), tok(:rparen), tok(:times), int(3)]
      assert Yecc.Arith.parse(tokens) == {:ok, {:times, {:plus, 1, 2}, 3}}
    end

    test "nonassoc rejects chaining" do
      assert Yecc.NonAssoc.parse([int(1), tok(:eq), int(2)]) == {:ok, {:eq, 1, 2}}

      assert {:error, {1, Yecc.NonAssoc, ["syntax error before: ", "eq"]}} =
               Yecc.NonAssoc.parse([int(1), tok(:eq), int(2), tok(:eq), int(3)])
    end
  end

  describe "parse/1" do
    test "grammar loaded from a file, nested lists" do
      tokens = [
        tok(:left_bracket),
        int(1),
        tok(:comma),
        tok(:left_bracket),
        int(2),
        tok(:comma),
        int(3),
        tok(:right_bracket),
        tok(:right_bracket)
      ]

      assert Yecc.Lists.parse(tokens) == {:ok, [1, [2, 3]]}
      assert Yecc.Lists.parse([tok(:left_bracket), tok(:right_bracket)]) == {:ok, []}
    end

    test "empty rules" do
      assert Yecc.Optional.parse([tok(:a), tok(:b)]) == {:ok, {:none, :done}}
      assert Yecc.Optional.parse([tok(:b), tok(:a), tok(:b)]) == {:ok, {:some, :done}}
    end

    test "syntax errors report the offending token" do
      assert {:error, {1, Yecc.Lists, ["syntax error before: ", "comma"]}} =
               Yecc.Lists.parse([tok(:left_bracket), int(1), tok(:comma), tok(:comma)])
    end

    test "unexpected end of input" do
      assert {:error, {_, Yecc.Lists, ["syntax error before: ", "__end__"]}} =
               Yecc.Lists.parse([tok(:left_bracket), int(1)])

      assert {:error, {_, Yecc.Lists, ["syntax error before: ", "__end__"]}} =
               Yecc.Lists.parse([])
    end

    test "return_error stops parsing" do
      assert Yecc.Failing.parse([{:x, 1, :ok}]) == {:ok, {:x, 1, :ok}}
      assert Yecc.Failing.parse([{:bad, 7, nil}]) == {:error, {7, Yecc.Failing, "bad token"}}
    end

    test "format_error" do
      assert Yecc.Lists.format_error(["syntax error before: ", "comma"]) ==
               "syntax error before: comma"

      assert Yecc.Failing.format_error("bad token") == "bad token"
    end

    test "uses the anno of the last token for the end of input" do
      assert {:error, {9, _, _}} = Yecc.Lists.parse([{:left_bracket, 9}])
    end
  end

  describe "conflicts" do
    test "expected shift/reduce conflicts are silent" do
      assert Yecc.Ambiguous.parse([int(1), tok(:plus), int(2)]) == {:ok, {:plus, 1, 2}}
    end

    test "unexpected shift/reduce conflicts are reported" do
      warnings =
        capture_io(:stderr, fn ->
          compile("""
          defmodule Yecc.Unexpected do
            use Yecc
            nonterminals e
            terminals plus int
            root e
            e ~> e plus e do {:plus, @1, @3} end
            e ~> int do @1 end
          end
          """)
        end)

      assert warnings =~ "shift/reduce conflict"
      assert warnings =~ "1 shift/reduce conflicts, expected 0"
    end

    test "reduce/reduce conflicts are errors" do
      assert_raise CompileError, ~r/unresolved grammar conflicts/, fn ->
        compile("""
        defmodule Yecc.ReduceReduce do
          use Yecc
          nonterminals s a b
          terminals x
          root s
          s ~> a do @1 end
          s ~> b do @1 end
          a ~> x do 1 end
          b ~> x do 2 end
        end
        """)
      end
    end
  end

  describe "grammar validation" do
    test "undefined symbol in a rule" do
      assert_raise RuntimeError, ~r/undeclared symbol :nope/, fn ->
        compile("""
        defmodule Yecc.Undeclared do
          use Yecc
          nonterminals s
          terminals x
          root s
          s ~> x nope do @1 end
        end
        """)
      end
    end

    test "root must be a nonterminal" do
      assert_raise RuntimeError, ~r/root :x is not a declared nonterminal/, fn ->
        compile("""
        defmodule Yecc.BadRoot do
          use Yecc
          nonterminals s
          terminals x
          root x
          s ~> x do @1 end
        end
        """)
      end
    end

    test "precedence for an unknown symbol" do
      assert_raise RuntimeError, ~r/unknown symbol :ghost/, fn ->
        compile("""
        defmodule Yecc.BadPrecedence do
          use Yecc
          nonterminals s
          terminals x
          root s
          left ghost 10
          s ~> x do @1 end
        end
        """)
      end
    end

    test "several grammars can be compiled in one VM" do
      for i <- 1..3 do
        compile("""
        defmodule Yecc.Many#{i} do
          use Yecc
          nonterminals s
          terminals x
          root s
          s ~> x do {#{i}, @1} end
        end
        """)

        assert apply(Module.concat(Yecc, "Many#{i}"), :parse, [[{:x, 1, :v}]]) ==
                 {:ok, {i, {:x, 1, :v}}}
      end
    end
  end

  describe "Yecc.Util.ShiftStates" do
    alias Yecc.Struct.{Reduce, Shift}
    alias Yecc.Util.ShiftStates

    defp shift(to), do: %Shift{state: to, pos: :z, precedence: {0, :none}, rule_number: 1}

    test "states with identical shift actions share a representative" do
      state_actions = [
        {0, [{[:a], shift(1)}]},
        {1, [{[:b], %Reduce{rule_number: 1, head: :s, number_of_daughters: 1}}]},
        {2, [{[:a], shift(1)}]},
        {3, [{[:a], shift(1)}]}
      ]

      assert ShiftStates.find_identical_shift_states(state_actions) ==
               [{0, 0}, {1, 1}, {2, 0}, {3, 0}]
    end

    test "partial shift states keep every action reachable" do
      shifts = for t <- [:a, :b, :c, :d, :e], do: {[t], shift(1)}

      state_actions =
        for n <- 0..5 do
          {n, shifts ++ [{[:"x#{n}"], shift(2)}]}
        end

      reprs = ShiftStates.find_identical_shift_states(state_actions)
      result = ShiftStates.find_partial_shift_states(state_actions, reprs)
      actions = Map.new(state_actions)

      assert length(result) == length(state_actions)

      for {state, {own, jump}} <- result do
        case jump do
          :jump_none -> assert own == actions[state]
          {_tag, _to, part} -> assert Enum.sort(own ++ part) == Enum.sort(actions[state])
        end
      end
    end
  end

  defp compile(source) do
    Code.compile_string(source)
  end
end
