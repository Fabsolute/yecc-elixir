defmodule Yecc do
  alias Yecc.Util
  alias Yecc.Struct.Rule

  defmacro __using__(opts) do
    file = Keyword.get(opts, :file)

    quote do
      @symbol_empty :__empty__
      @symbol_end :__end__
      @nonterminals []
      @terminals [@symbol_empty]

      @precedences []
      @rules []
      @expect 0

      import unquote(__MODULE__)
      @before_compile unquote(__MODULE__)

      load(unquote(file))
    end
  end

  defmacro __before_compile__(env) do
    case :global.trans(
           {:yecc_compile, self()},
           fn -> compile_grammar(env) end,
           [node()],
           :infinity
         ) do
      :aborted -> raise "could not acquire the yecc compile lock"
      result -> result
    end
  end

  defp compile_grammar(env) do
    Util.Table.cleanup_tables()
    Util.Table.initialize_tables()

    [
      &check_grammar/1,
      &prepare_attributes/1,
      &Util.create_symbol_table/1,
      &Util.create_codeds/1,
      &Util.compute_states/1,
      &Util.create_precedence_table/1,
      &Util.compute_parse_actions/1,
      &Util.action_conflicts/1,
      &Util.report_conflicts/1
    ]
    |> Enum.each(& &1.(env.module))

    generated = Util.generate_functions(env.module)

    table_contents =
      [
        :symbol_table,
        :rule_pointer_to_rule,
        :codeds,
        :rule_pointer_rhs,
        :rule_pointer_info,
        :get_states,
        :parse_actions,
        :state_reprs,
        :partial_shift_states
      ]
      |> Enum.map(&{&1, Util.Table.get_content(&1)})

    contents =
      [:precedences, :root, :nonterminals, :terminals, :rules, :expect]
      |> Enum.map(&Module.get_attribute(env.module, &1))

    all_contents = (contents ++ table_contents) |> Macro.escape()

    Util.Table.cleanup_tables()

    quote do
      @doc false
      def yecc_tables, do: unquote(all_contents)

      @doc """
      Parses a list of tokens (`{category, anno, value}` or `{category, anno}`).
      Returns `{:ok, value}` or `{:error, {anno, module, message}}`.
      """
      def parse(tokens) when is_list(tokens) do
        yeccpars1(tokens ++ [{:__end__, yecc_end_anno(tokens)}], 0, [], [])
      catch
        :throw, {:error, {_, __MODULE__, _}} = error -> error
      end

      def return_error(line, message) do
        throw({:error, {line, __MODULE__, message}})
      end

      def format_error(message) do
        case message do
          [_ | _] -> message |> List.flatten() |> Enum.map_join(&to_string/1)
          _ -> to_string(message)
        end
      end

      defp yecc_end_anno([]), do: 1
      defp yecc_end_anno(tokens), do: tokens |> List.last() |> elem(1)

      defp yeccpars1([t | ts], state, ss, stack) do
        yeccpars2(state, elem(t, 0), ss, stack, t, ts)
      end

      defp yeccpars1([], _state, _ss, _stack) do
        {:error, {:end_of_tokens, __MODULE__, ["unexpected end of tokens"]}}
      end

      defp yeccerror(token) do
        text =
          case token do
            {_category, _anno, value} -> inspect(value)
            {category, _anno} -> Atom.to_string(category)
          end

        {:error, {elem(token, 1), __MODULE__, ["syntax error before: ", text]}}
      end

      unquote_splicing(generated)
    end
  end

  defmacro {name, _meta, nil} ~> context do
    {context, right} =
      Util.get_names(context)
      |> List.pop_at(-1)

    context = Macro.escape(context)

    quote do
      @rules @rules ++
               [%Rule{symbols: [unquote(name) | unquote(right)], tokens: unquote(context)}]
    end
  end

  defmacro root(context) do
    [context] = Util.get_names(context)

    quote do
      @root unquote(context)
    end
  end

  defmacro expect(value) do
    quote do
      @expect unquote(value)
    end
  end

  defmacro nonterminals(context) do
    context = context |> Util.clear_context() |> Enum.flat_map(&Util.get_names/1)

    quote do
      @nonterminals @nonterminals ++ unquote(context)
    end
  end

  defmacro terminals(context) do
    context = context |> Util.clear_context() |> Enum.flat_map(&Util.get_names/1)

    quote do
      @terminals @terminals ++ unquote(context)
    end
  end

  for precedence_name <- [:right, :left, :nonassoc, :unary] do
    defmacro unquote(:"#{precedence_name}")(context) do
      {precedence, context} =
        Util.get_names(context)
        |> List.pop_at(-1)

      precedences =
        Enum.map(context, &{&1, precedence, unquote(precedence_name)})
        |> Macro.escape()

      quote do
        @precedences @precedences ++ unquote(precedences)
      end
    end
  end

  defmacro load(nil), do: nil

  defmacro load(file) do
    [Path.dirname(__CALLER__.file), file]
    |> Path.join()
    |> File.read!()
    |> Code.string_to_quoted!()
  end

  defp check_grammar(module) do
    root = Module.get_attribute(module, :root)
    nonterminals = Module.get_attribute(module, :nonterminals)
    terminals = Module.get_attribute(module, :terminals)
    rules = Module.get_attribute(module, :rules)
    precedences = Module.get_attribute(module, :precedences)

    cond do
      root == nil -> raise "root missing"
      nonterminals == [] -> raise "nonterminals missing"
      terminals == [] -> raise "terminals missing"
      rules == [] -> raise "rules missing"
      true -> :ok
    end

    all = terminals ++ nonterminals

    if all != Enum.uniq(all) do
      raise "terminals and nonterminals should be unique"
    end

    if root not in nonterminals do
      raise "root #{inspect(root)} is not a declared nonterminal"
    end

    for %Rule{symbols: [head | body]} <- rules do
      if head not in nonterminals do
        raise "rule head #{inspect(head)} is not a declared nonterminal"
      end

      for symbol <- body, symbol not in all do
        raise "undeclared symbol #{inspect(symbol)} in rule for #{inspect(head)}"
      end
    end

    for {name, _, _} <- precedences, name not in all do
      raise "precedence declared for unknown symbol #{inspect(name)}"
    end

    precedences = Enum.map(precedences, &elem(&1, 0))

    if precedences != Enum.uniq(precedences) do
      raise "precedences should be unique"
    end
  end

  defp prepare_attributes(module) do
    nonterminals = Module.get_attribute(module, :nonterminals) |> Enum.sort()
    symbol_empty = Module.get_attribute(module, :symbol_empty)

    terminals =
      Module.get_attribute(module, :terminals)
      |> Enum.reject(&(&1 == symbol_empty))
      |> Enum.sort()
      |> then(&[symbol_empty | &1])

    Module.put_attribute(module, :terminals, terminals)
    Module.put_attribute(module, :nonterminals, [{} | nonterminals])

    root = Module.get_attribute(module, :root)
    rules = Module.get_attribute(module, :rules)

    rules =
      [%Rule{symbols: [{}, root], tokens: []} | rules]
      |> Enum.with_index()
      |> Enum.map(fn {rule, index} -> %{rule | n: index} end)

    Module.put_attribute(module, :rules, rules)
  end
end
