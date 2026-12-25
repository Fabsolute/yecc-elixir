defmodule Yecc.Util.ShiftStates do
  @moduledoc false

  # Port of `find_identical_shift_states/1` and `find_partial_shift_states/2`
  # from Erlang's `yecc.erl`.
  #
  # States are given as `[{state_number, [{look_ahead, action}]}]`, sorted by
  # state number, as produced by `Yecc.Util.Generator`.

  alias Yecc.Struct.Shift

  defmodule PartData do
    @moduledoc false
    defstruct name: nil, eq_state: [], actions: [], n_actions: 0, states: []
  end

  @doc """
  Returns `[{state, state_repr}]`, sorted by state. States consisting only of
  shift actions with identical actions share the first of them as their
  representative.
  """
  def find_identical_shift_states(state_actions) do
    {shift_only, not_shift_only} =
      state_actions
      |> Enum.map(fn {state, actions} -> {actions, state} end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.split_with(fn {actions, _states} -> shift_actions_only?(actions) end)

    reprs =
      for({_actions, [repr | _] = states} <- shift_only, state <- states, do: {state, repr}) ++
        for {_actions, states} <- not_shift_only, state <- states, do: {state, state}

    List.keysort(reprs, 0)
  end

  @doc """
  Returns `[{state, {actions, jump}}]`, sorted by state, where `jump` is
  `:jump_none` or `{:jump_some | :jump_all, to_state, part}`; `part` is the
  list of actions that were extracted from the state's own `actions` and can
  be reached through a jump to `to_state` instead.
  """
  def find_partial_shift_states(state_actions, state_reprs) do
    state_actions_map =
      for {{state, actions}, {state, state}} <- Enum.zip(state_actions, state_reprs),
          shift_actions_only?(actions),
          into: %{},
          do: {state, Enum.uniq(Enum.sort(actions))}

    # Actions occurring in exactly the same set of states form a part.
    parts =
      state_actions_map
      |> Enum.flat_map(fn {state, actions} -> Enum.map(actions, &{&1, state}) end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {action, states} -> {Enum.sort(states), action} end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.map(fn {states, actions} -> {states, Enum.sort(actions)} end)
      |> Enum.sort_by(&elem(&1, 1))

    actions_to_states =
      for {state, actions} <- state_actions_map, reduce: %{} do
        acc -> Map.update(acc, actions, [state], &[state | &1])
      end

    part_data_list =
      parts
      |> Enum.with_index(1)
      |> Enum.map(fn {{states, actions}, name} ->
        %PartData{
          name: name,
          eq_state: actions_to_states |> Map.get(actions, []) |> Enum.sort(),
          actions: actions,
          n_actions: length(actions),
          states: states
        }
      end)

    selected = select_parts(part_data_list)

    j1 =
      for {_w, %PartData{actions: actions, eq_state: [], states: [first | _] = states}} <-
            selected,
          state <- states,
          do: {state, actions, {:jump_some, first}}

    j2 =
      for {_w, %PartData{actions: actions, eq_state: eq_states, states: states}} <- selected,
          to <- eq_states,
          state <- states,
          state != to,
          do: {state, actions, {:jump_all, to}}

    jumps = List.keysort(j1 ++ j2, 0)
    jump_states = jumps |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort()

    {jump, no_jump} = Enum.split_with(state_actions, &(elem(&1, 0) in jump_states))

    result =
      for({state, actions} <- no_jump, do: {state, {actions, :jump_none}}) ++
        for {{state, actions}, {state, part, {tag, to}}} <- Enum.zip(jump, jumps) do
          {state, {actions -- part, {tag, to, part}}}
        end

    true = length(result) == length(state_actions)
    List.keysort(result, 0)
  end

  # Very greedy. By no means optimal.
  defp select_parts([]), do: []

  defp select_parts(part_data_list) do
    [{w, %PartData{n_actions: n_actions, states: s} = pd} | ws] =
      part_data_list
      |> Enum.map(&{score(&1), &1})
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.reverse()

    if w < 8 do
      []
    else
      # Cannot extract more clauses from the chosen part's states.
      nl =
        for {w1, %PartData{states: s0} = d} <- ws,
            w1 > 0,
            new_s = s0 -- s,
            new_s != [],
            do: %{d | states: new_s}

      if length(s) == 1 or n_actions == 1 do
        select_parts(nl)
      else
        [{w, pd} | select_parts(nl)]
      end
    end
  end

  # Does it pay off to extract clauses into a new function?
  # A call costs 8, a clause (per action) 28 and a new function 36.
  defp score(%PartData{n_actions: n_actions, eq_state: [], states: s}) do
    length(s) * n_actions * 28 - (36 + n_actions * 28 + length(s) * 8)
  end

  defp score(%PartData{n_actions: n_actions, states: s}) do
    (length(s) - 1) * n_actions * 28 - 8 * (length(s) - 1)
  end

  defp shift_actions_only?(actions) do
    Enum.all?(actions, &match?({_, %Shift{}}, &1))
  end
end
