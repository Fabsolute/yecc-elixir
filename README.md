# Yecc

An Elixir port of Erlang's [`yecc`](https://www.erlang.org/doc/apps/parsetools/yecc.html)
parser generator. Grammars are written with Elixir macros and the parser is
generated into your module at compile time. There is no separate build step
and no generated source file to check in.

## Features

- Grammar definition in Elixir: terminals, nonterminals, rules, operator
  precedence and associativity.
- Rule bodies are plain Elixir. `@1`, `@2`, ... refer to the values of the
  symbols on the right-hand side.
- Conflict detection at compile time with clear errors and warnings.
- Several grammars can be compiled in the same VM.

## Installation

Not published on Hex yet. Add it as a Git dependency:

```elixir
def deps do
  [
    {:yecc, github: "Fabsolute/yecc-elixir"}
  ]
end
```

Requires Elixir `~> 1.14`.

## Quick start

```elixir
defmodule Arith do
  use Yecc

  nonterminals e
  terminals plus times int
  root e

  left plus 10
  left times 20

  e ~> e plus e do {:plus, @1, @3} end
  e ~> e times e do {:times, @1, @3} end
  e ~> int do elem(@1, 2) end
end

# 1 + 2 * 3
Arith.parse([{:int, 1, 1}, {:plus, 1}, {:int, 1, 2}, {:times, 1}, {:int, 1, 3}])
#=> {:ok, {:plus, 1, {:times, 2, 3}}}
```

Tokens are tuples of the form `{category, anno, value}` or `{category, anno}`.
The category is the name of a terminal in the grammar and `anno` is location
information (a line number or anything else). `{:__end__, anno}` is appended to
the token list automatically.

## Grammar syntax

Inside a module that calls `use Yecc`:

| Declaration | Meaning |
|---|---|
| `nonterminals a b c` | Nonterminal symbols. Use `nonterminals do ... end` for several lines |
| `terminals x y z` | Terminal symbols. Also available as `terminals do ... end` |
| `root a` | Start symbol, must be a nonterminal |
| `left`, `right`, `nonassoc`, `unary` followed by `symbol n` | Precedence `n` (higher binds tighter) and associativity |
| `expect n` | Expected number of shift/reduce conflicts, defaults to 0 |
| `a ~> b c do ... end` | Grammar rule |
| `a ~> __empty__ do ... end` | Empty rule |

The grammar can live in a separate file. The path is relative to the directory
of the file that calls `use`:

```elixir
defmodule MyParser do
  use Yecc, file: "my_grammar.exs"
end
```

The file contains the same declarations without the surrounding module.

Rule bodies can call private helper functions defined in the module
(for example `extract_token/1` in `examples/example.ex`).

## API

The generated module defines:

| Function | Description |
|---|---|
| `parse(tokens)` | Returns `{:ok, value}` or `{:error, {anno, Module, message}}` |
| `return_error(anno, message)` | Called from rule code, stops parsing with `{:error, {anno, Module, message}}` |
| `format_error(message)` | Turns an error message into a string |
| `yecc_tables/0` | Returns the tables used during generation, for debugging |

A syntax error looks like this:

```elixir
{:error, {1, Arith, ["syntax error before: ", "plus"]}}
```

## Compile-time errors and warnings

**Errors (compilation stops):**
- Undefined symbol, undefined rule head, or a `root` that is not a nonterminal.
- A name used both as terminal and nonterminal, a duplicated precedence
  declaration, or a precedence for an unknown symbol.
- Reduce/reduce conflicts and conflicts that precedence cannot resolve.

**Warnings:**
- If the number of shift/reduce conflicts differs from `expect`, every conflict
  and the total are printed. Conflicts resolved by precedence and associativity
  are not counted.

## Examples

| File | Contents |
|---|---|
| `examples/example.ex` | A small list grammar with precedence declarations |
| `examples/yecc_grammer.ex` | Port of Erlang yecc's own grammar |
| `examples/elixir_parser.ex` | Port of the Elixir parser (`elixir_parser.yrl`), about 600 states. Compiling it takes about two minutes |

## Project layout

```
lib/
  yecc.ex                  grammar DSL, compile pipeline, parse/1 skeleton
  yecc/struct/             Rule, Item, Shift, Reduce, Ctx
  yecc/util.ex             entry points for the pipeline steps
  yecc/util/
    states.ex              first sets, automaton states, goto table
    action.ex              shift/reduce/accept actions per state
    conflict.ex            conflict detection, resolution and reporting
    shift_states.ex        sharing of identical shift states (code size)
    generator.ex           parser code generation
    table.ex, code.ex, bitwise.ex   ETS/Agent tables, symbol coding, bit sets
examples/                  example grammars
```

## How it works

At compile time (`@before_compile`) the grammar is checked, the parser
automaton and its action table are computed, conflicts are resolved with the
precedence declarations, and the parser is emitted as ordinary private
functions in your module: one function per state, one per reduced rule and one
goto function per nonterminal, all calling each other in tail position. This
follows `yecc.erl` closely, including its shift-state sharing optimizations.

The computation uses named ETS tables and Agents, so compilation is serialized
with `:global.trans/4` and the tables are cleaned up before and after each grammar.

## Differences from Erlang yecc

- Grammars are written with Elixir macros and rule bodies are Elixir code.
- The output is `defp` functions inside the compiled module, not an `.erl` file.
- `parse_and_scan`, `endsymbol`, `expect_n_states` and the verbose report are
  not supported. Unused terminal/nonterminal warnings are not emitted.

## Development

```bash
mix deps.get
mix compile
mix test
mix format --check-formatted
```

The tests (`test/yecc_test.exs`) cover precedence and associativity, empty
rules, file-based grammars, error reporting, conflict handling, grammar
validation and the shift-state sharing. The large example grammars in
`examples/` are not part of the test run because compiling
`examples/elixir_parser.ex` takes about two minutes.
