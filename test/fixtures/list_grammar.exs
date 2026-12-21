nonterminals list(elems(elem))
terminals left_bracket(right_bracket(comma(int)))

root list

list
~> left_bracket right_bracket do
  []
end

list
~> left_bracket elems(right_bracket) do
  @2
end

elems
~> elem do
  [@1]
end

elems
~> elem comma(elems) do
  [@1 | @3]
end

elem
~> int do
  elem(@1, 2)
end

elem
~> list do
  @1
end
