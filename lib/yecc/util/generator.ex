defmodule Yecc.Util.Generator do
  @moduledoc false

  # Generates the parser, like yecc.erl does: one function per LR state, one
  # per reduced rule and one goto function per nonterminal, all calling each
  # other in tail position.
  #
  #     yeccpars2_N(state, cat, states, stack, token, tokens)
  #
  # `state` is the current state, `states` the states below it and `stack` the
  # symbol values (top first). `cat` is the category of the look-ahead `token`.

  alias Yecc.Struct.{Reduce, Rule, Shift}
  alias Yecc.Util.{ShiftStates, Table}

  def generate_functions() do
    parse_actions = Table.get_instance_parse_actions() |> sort_parse_actions()
    Table.store_instance_parse_actions(parse_actions)

    state_reprs = ShiftStates.find_identical_shift_states(parse_actions)
    Table.store_instance_state_reprs(state_reprs)

    partial_shift_states = ShiftStates.find_partial_shift_states(parse_actions, state_reprs)
    Table.store_instance_partial_shift_states(partial_shift_states)

    generate_code(state_reprs, partial_shift_states)
  end

  defp generate_code(state_reprs, partial_shift_states) do
    reprs = Map.new(state_reprs)
    states = Enum.filter(partial_shift_states, fn {n, _} -> Map.fetch!(reprs, n) == n end)

    cont_parts =
      for({_n, {_, {:jump_some, to, part}}} <- states, do: {to, part})
      |> Enum.uniq_by(&elem(&1, 0))

    reduces =
      (Enum.flat_map(states, fn {_n, {actions, _}} -> reduces_of(actions) end) ++
         Enum.flat_map(cont_parts, fn {_n, part} -> reduces_of(part) end))
      |> Enum.uniq_by(& &1.rule_number)

    [
      dispatcher(state_reprs),
      Enum.map(states, &state_function/1),
      Enum.map(cont_parts, &cont_function/1),
      Enum.map(reduces, &reduce_function/1),
      goto_functions(reduces)
    ]
    |> List.flatten()
  end

  defp v(name), do: Macro.var(name, __MODULE__)

  defp args(names), do: Enum.map(names, &v/1)

  defp defclause(name, args, guard, body) do
    if guard do
      quote do
        defp unquote(name)(unquote_splicing(args)) when unquote(guard), do: unquote(body)
      end
    else
      quote do
        defp unquote(name)(unquote_splicing(args)), do: unquote(body)
      end
    end
  end

  defp state_name(n), do: :"yeccpars2_#{n}"
  defp cont_name(n), do: :"yeccpars2_#{n}_cont"
  defp reduce_name(rule_number), do: :"yeccreduce_#{rule_number}"
  defp goto_name(head), do: :"yeccgoto_#{head}"

  # yeccpars2(state, ...) -> yeccpars2_<representative of state>(state, ...)
  defp dispatcher(state_reprs) do
    rest = args([:cat, :ss, :stack, :t, :ts])

    for {n, repr} <- state_reprs do
      defclause(:yeccpars2, [n | rest], nil, {state_name(repr), [], [n | rest]})
    end
  end

  defp state_function({n, {actions, jump}}) do
    name = state_name(n)
    all = args([:s, :cat, :ss, :stack, :t, :ts])

    fallthrough =
      case jump do
        :jump_none -> error_clause(name)
        {:jump_some, to, _part} -> defclause(name, all, nil, {cont_name(to), [], all})
        {:jump_all, to, _part} -> defclause(name, all, nil, {state_name(to), [], all})
      end

    Enum.flat_map(actions, &action_clauses(name, &1)) ++ [fallthrough]
  end

  # Shift actions shared between several states (see ShiftStates).
  defp cont_function({n, part}) do
    name = cont_name(n)
    Enum.flat_map(part, &action_clauses(name, &1)) ++ [error_clause(name)]
  end

  defp error_clause(name) do
    defclause(
      name,
      args([:_s, :_cat, :_ss, :_stack, :t, :_ts]),
      nil,
      quote(do: yeccerror(unquote(v(:t))))
    )
  end

  defp action_clauses(name, {look_ahead, action}) do
    [s, cat, ss, stack, t, ts] = args([:s, :cat, :ss, :stack, :t, :ts])

    case action do
      %Shift{state: to} ->
        [terminal] = look_ahead

        body =
          quote do
            yeccpars1(unquote(ts), unquote(to), [unquote(s) | unquote(ss)], [
              unquote(t) | unquote(stack)
            ])
          end

        [defclause(name, [s, terminal, ss, stack, t, ts], nil, body)]

      %Reduce{rule_number: rule_number} ->
        guard = quote(do: unquote(cat) in unquote(look_ahead))

        [
          defclause(
            name,
            [s, cat, ss, stack, t, ts],
            guard,
            {reduce_name(rule_number), [], [s, cat, ss, stack, t, ts]}
          )
        ]

      :accept ->
        [:__end__] = look_ahead
        value = v(:value)
        stack_pattern = [{:|, [], [value, v(:_stack)]}]

        [
          defclause(
            name,
            [v(:_s), :__end__, v(:_ss), stack_pattern, v(:_t), v(:_ts)],
            nil,
            quote(do: {:ok, unquote(value)})
          )
        ]

      :nonassoc ->
        # nonassoc: neither shift nor reduce, so the catch-all reports an error
        []
    end
  end

  defp reduces_of(actions), do: for({_la, %Reduce{} = reduce} <- actions, do: reduce)

  defp reduce_function(%Reduce{rule_number: rule_number, head: head, number_of_daughters: n}) do
    {_, %Rule{tokens: tokens}} = Table.get_rule_pointer_to_rule(rule_number)
    name = reduce_name(rule_number)
    goto = goto_name(head)

    used = used_args(tokens)
    code = replace_args(tokens)
    [cat, ss, stack, t, ts] = args([:cat, :ss, :stack, :t, :ts])

    if n == 0 do
      s = v(:s)

      body =
        quote do
          unquote(goto)(
            unquote(s),
            unquote(cat),
            unquote(ss),
            [unquote(code) | unquote(stack)],
            unquote(t),
            unquote(ts)
          )
        end

      defclause(name, [s, cat, ss, stack, t, ts], nil, body)
    else
      top = v(:top)
      states_pattern = List.duplicate(v(:_), n - 1) ++ [{:|, [], [top, ss]}]

      # The deepest symbol of the rule (@1) is the last one in the pattern.
      values = for k <- n..1//-1, do: if(k in used, do: v(:"v#{k}"), else: v(:"_v#{k}"))
      {init, [last]} = Enum.split(values, -1)
      stack_pattern = init ++ [{:|, [], [last, stack]}]

      body =
        quote do
          unquote(goto)(
            unquote(top),
            unquote(cat),
            unquote(ss),
            [unquote(code) | unquote(stack)],
            unquote(t),
            unquote(ts)
          )
        end

      defclause(name, [v(:_s), cat, states_pattern, stack_pattern, t, ts], nil, body)
    end
  end

  # The argument numbers used as `@n` in the user's code.
  defp used_args(tokens) do
    {_, used} =
      Macro.prewalk(tokens, MapSet.new(), fn
        {:@, _, [k]} = node, acc when is_integer(k) -> {node, MapSet.put(acc, k)}
        node, acc -> {node, acc}
      end)

    used
  end

  defp replace_args(tokens) do
    Macro.prewalk(tokens, fn
      {:@, _, [k]} when is_integer(k) -> v(:"v#{k}")
      node -> node
    end)
  end

  defp goto_functions(reduces) do
    heads = reduces |> Enum.map(& &1.head) |> Enum.uniq()

    for {{from, symbol}, to} <- Enum.sort(Table.get_all_goto()), symbol in heads do
      [cat, ss, stack, t, ts] = args([:cat, :ss, :stack, :t, :ts])

      body =
        quote do
          yeccpars2(
            unquote(to),
            unquote(cat),
            [unquote(from) | unquote(ss)],
            unquote(stack),
            unquote(t),
            unquote(ts)
          )
        end

      defclause(goto_name(symbol), [from, cat, ss, stack, t, ts], nil, body)
    end
  end

  defp sort_parse_actions(list) do
    list
    |> Enum.map(fn {n, look_ahead_actions} ->
      {n, sort_parse_actions1(look_ahead_actions)}
    end)
  end

  defp sort_parse_actions1(look_ahead_actions) do
    [
      &(&1 == :accept),
      &is_struct(&1, Shift),
      &is_struct(&1, Reduce),
      &(&1 == :nonassoc)
    ]
    |> Enum.flat_map(
      &Enum.filter(look_ahead_actions, fn action ->
        action |> elem(1) |> &1.()
      end)
    )
  end
end
