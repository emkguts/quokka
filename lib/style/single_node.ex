# Copyright 2024 Adobe. All rights reserved.
# Copyright 2025 SmartRent. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

defmodule Quokka.Style.SingleNode do
  @moduledoc """
  Simple 1-1 rewrites all crammed into one module to make for more efficient traversals

  Credo Rules addressed:

  * Credo.Check.Consistency.ParameterPatternMatching
  * Credo.Check.Readability.LargeNumbers
  * Credo.Check.Readability.ParenthesesOnZeroArityDefs
  * Credo.Check.Readability.PreferImplicitTry
  * Credo.Check.Readability.StringSigils
  * Credo.Check.Readability.WithSingleClause
  * Credo.Check.Refactor.CondStatements
  * Credo.Check.Refactor.RedundantWithClauseResult
  * Credo.Check.Refactor.WithClauses
  * Credo.Check.Warning.ExpensiveEmptyEnumCheck
  """

  @behaviour Quokka.Style

  alias Quokka.Style
  alias Quokka.Zipper

  @closing_delimiters [~s|"|, ")", "}", "|", "]", "'", ">", "/"]

  # Kernel infix/unary operators, mirroring `Quokka.Style.Pipes`. `!` and `not` are unary-only;
  # everything else is a binary operator, with `-` and `+` doubling as unary operators.
  @kernel_ops [
    :++,
    :--,
    :&&,
    :||,
    :in,
    :-,
    :*,
    :+,
    :/,
    :>,
    :<,
    :<=,
    :>=,
    :==,
    :and,
    :or,
    :!=,
    :!==,
    :===,
    :<>,
    :!,
    :not
  ]
  @kernel_unary_ops [:-, :+, :!, :not]
  @kernel_binary_ops @kernel_ops -- [:!, :not]

  # Special forms (`<<>>`, `{}`, `%{}`, `^`, `for`, `with`, etc.) can't be captured by name,
  # so `&<<&1>>` must not become `&<<>>/1`.
  @special_forms Kernel.SpecialForms.__info__(:macros) |> Keyword.keys() |> Enum.uniq()

  # `|> Timex.now()` => `|> Timex.now()`
  # skip over pipes into `Timex.now/1` so that we don't accidentally rewrite it as DateTime.utc_now/1
  def run({{:|>, _, [_, {{:., _, [{:__aliases__, _, [:Timex]}, :now]}, _, []}]}, _} = zipper, ctx),
    do: {:skip, zipper, ctx}

  # `|> Timex.today()` => `|> Timex.today()`
  # skip over pipes into `Timex.today/1` so that we don't accidentally rewrite it as Date.utc_today/1
  def run({{:|>, _, [_, {{:., _, [{:__aliases__, _, [:Timex]}, :today]}, _, []}]}, _} = zipper, ctx),
    do: {:skip, zipper, ctx}

  # A pipe-fed `Enum.reduce/3` (`lhs |> Enum.reduce(acc, reducer)`) reaches node
  # styling as its inner `Enum.reduce(acc, reducer)`, which is shaped exactly
  # like `Enum.reduce/2`. The reduce/2 => Enum.sum rewrite would treat the
  # accumulator as the enumerable and emit `Enum.sum(acc)`; re-piped that is
  # `Enum.sum/2`, which exists in no Elixir version. The zero-accumulator pure
  # sum is handled at the pipe node itself (`|> Enum.reduce(0, &+/2)` =>
  # `|> Enum.sum()`); here we only decline the rewrite for the genuine reduce/3
  # form, while still traversing so the rest of the tree is styled.
  def run({{{:., _, [{:__aliases__, _, [:Enum]}, :reduce]}, _, [_, _]} = reduce, meta} = zipper, ctx) do
    case Zipper.up(zipper) do
      {{:|>, _, [_, ^reduce]}, _} -> {:cont, zipper, ctx}
      _ -> {:cont, {style(reduce), meta}, ctx}
    end
  end

  # Skip expensive empty enum check rewrites when inside guard clauses
  def run({node, meta} = zipper, ctx) when elem(node, 0) in [:>, :<, :==, :===, :!=, :and] do
    if in_guard?(zipper) do
      {:cont, {style_guard(node), meta}, ctx}
    else
      {:cont, {style(node), meta}, ctx}
    end
  end

  # Fold a non-piped `Kernel` operator call back into an inline operator expression:
  #
  #     Kernel./(total, size)  =>  total / size
  #     Kernel.-(x)            =>  -x
  #
  # Piped `Kernel` ops (`a |> Kernel.++(b)`) are intentionally left alone.
  def run({{{:., _, [{:__aliases__, _, [:Kernel]}, op]}, meta, args}, _} = zipper, ctx) when op in @kernel_ops do
    if piped_rhs?(zipper) or not valid_kernel_arity?(op, args) do
      {:cont, zipper, ctx}
    else
      {:cont, Zipper.replace(zipper, {op, [line: meta[:line]], args}), ctx}
    end
  end

  # The mapper disappears in this rewrite, so move its comments above the resulting call.
  def run(
        {{{:., _, [{:__aliases__, _, [:Map]}, :new]}, _,
          [{{:., _, [{:__aliases__, _, [:Enum]}, :group_by]}, _, [_, _]}, mapper]} = node, meta},
        ctx
      ) do
    styled = style(node)

    comments =
      if styled == node,
        do: ctx.comments,
        else: Style.move_comments_before(ctx.comments, mapper, Style.statement_line({node, meta}))

    {:cont, {styled, meta}, %{ctx | comments: comments}}
  end

  # `String.starts_with?(s, "a") or String.starts_with?(s, "b")` => `String.starts_with?(s, ["a", "b"])`
  # Same for `String.ends_with?/2` and `String.contains?/2`, and for `||` chains.
  # Handled in `run/2` so we skip nodes already traversed as part of an enclosing `or`/`||` chain,
  # keeping traversal O(N) on long boolean chains.
  def run({{op, _, [_, _]} = node, meta} = zipper, ctx) when op in [:or, :||] do
    if Quokka.Config.inefficient_function_rewrites?() and not parent_in_or_chain?(zipper) do
      {:cont, {merge_string_affix_checks(node), meta}, ctx}
    else
      {:cont, zipper, ctx}
    end
  end

  def run({node, meta}, ctx), do: {:cont, {style(node), meta}, ctx}

  # True when `zipper`'s focused `or`/`||` node was already flattened into an enclosing `or`/`||`
  # chain (either as any left child of an `or`/`||`, or as the right child of the same operator).
  defp parent_in_or_chain?({{op, _, _} = node, _} = zipper) do
    case Zipper.up(zipper) do
      {{parent_op, _, [^node, _rhs]}, _} when parent_op in [:or, :||] -> true
      {{^op, _, [_lhs, ^node]}, _} -> true
      _ -> false
    end
  end

  # True when the focused node is the right-hand side of a pipe (`lhs |> focused`).
  defp piped_rhs?(zipper) do
    case Zipper.up(zipper) do
      {{:|>, _, [_lhs, rhs]}, _} -> rhs == Zipper.node(zipper)
      _ -> false
    end
  end

  defp valid_kernel_arity?(op, [_]), do: op in @kernel_unary_ops
  defp valid_kernel_arity?(op, [_, _]), do: op in @kernel_binary_ops
  defp valid_kernel_arity?(_op, _args), do: false

  # rewrite double-quote strings with >= 4 escaped double-quotes as sigils
  defp style({:__block__, [{:delimiter, ~s|"|} | meta], [string]} = node) when is_binary(string) do
    # running a regex against every double-quote delimited string literal in a codebase doesn't have too much impact
    # on adobe's internal codebase, but perhaps other codebases have way more literals where this'd have an impact?
    if string =~ ~r/".*".*".*"/ do
      # choose whichever delimiter would require the least # of escapes,
      # ties being broken by our stylish ordering of delimiters (reflected in the 1-8 values)
      {closer, _} =
        string
        |> String.codepoints()
        |> Stream.filter(&(&1 in @closing_delimiters))
        |> Stream.concat(@closing_delimiters)
        |> Enum.frequencies()
        |> Enum.min_by(fn
          {~s|"|, count} -> {count, 1}
          {")", count} -> {count, 2}
          {"}", count} -> {count, 3}
          {"|", count} -> {count, 4}
          {"]", count} -> {count, 5}
          {"'", count} -> {count, 6}
          {">", count} -> {count, 7}
          {"/", count} -> {count, 8}
        end)

      delimiter =
        case closer do
          ")" -> "("
          "}" -> "{"
          "]" -> "["
          ">" -> "<"
          closer -> closer
        end

      {:sigil_s, [{:delimiter, delimiter} | meta], [{:<<>>, [line: meta[:line]], [string]}, []]}
    else
      node
    end
  end

  # `~w(foo bar)a` => `[:foo, :bar]`, `~w(foo bar)` => `["foo", "bar"]`
  #
  # Leaves alone sigils with interpolation or escape sequences (`~w(foo\sbar)` is two words), and `c` modifiers.
  # (The parser has already unescaped escaped delimiters like `~w(foo\)bar)`, so those are fine.)
  # A sorted multi-line sigil (`# quokka:sort`) has several binary parts, hence joining them.
  defp style({:sigil_w, meta, [{:<<>>, _, parts}, modifiers]} = node) do
    with true <- Quokka.Config.sigils?(),
         true <- modifiers in [[], ~c"s", ~c"a"],
         true <- Enum.all?(parts, &is_binary/1),
         string = Enum.join(parts),
         false <- String.contains?(string, "\\") do
      heredoc? = meta[:delimiter] in [~s|"""|, ~s|'''|]

      first_line =
        if heredoc? do
          meta[:line] + 1
        else
          meta[:line]
        end

      [first_text | rest] = lines = String.split(string, "\n")

      words =
        for {text, line} <- Enum.with_index(lines, first_line),
            word <- String.split(text) do
          case modifiers do
            ~c"a" -> {:__block__, [line: line], [String.to_atom(word)]}
            _string_modifiers -> {:__block__, [delimiter: ~s|"|, line: line], [word]}
          end
        end

      base_list_meta = [closing: [line: first_line + length(lines) - 1], line: meta[:line]]
      opens_with_newline? = heredoc? or (rest != [] and String.trim(first_text) == "")

      list_meta =
        if opens_with_newline? do
          [{:newlines, 1} | base_list_meta]
        else
          base_list_meta
        end

      {:__block__, list_meta, [words]}
    else
      _ -> node
    end
  end

  # Add / Correct `_` location in large numbers. Formatter handles large number (>5 digits) rewrites,
  # but doesn't rewrite typos like `100_000_0`, so it's worthwhile to have Quokka do this
  #
  # `?-` isn't part of the number node - it's its parent - so all numbers are positive at this point
  defp style({:__block__, meta, [number]}) when is_number(number) do
    if number > Quokka.Config.large_numbers_gt() do
      # Checking here rather than in the anonymous function due to compiler bug https://github.com/elixir-lang/elixir/issues/10485
      integer? = is_integer(number)

      meta =
        Keyword.update!(meta, :token, fn
          "0x" <> _ = token ->
            token

          "0b" <> _ = token ->
            token

          "0o" <> _ = token ->
            token

          token when integer? ->
            delimit(token)

          # is float
          token ->
            [int_token, decimals] = String.split(token, ".")
            "#{delimit(int_token)}.#{decimals}"
        end)

      {:__block__, meta, [number]}
    else
      {:__block__, meta, [number]}
    end
  end

  ## INEFFICIENT FUNCTION REWRITES
  # Keep in mind when rewriting a `/n::pos_integer` arity function here that it should also be added
  # to the pipes rewriting rules, where it will appear as `/n-1`

  # Enum.into(enum, empty_map[, ...]) => Map.new(enum[, ...])
  defp style({{:., _, [{:__aliases__, _, [:Enum]}, :into]} = into, m, [enum, collectable | rest]} = node) do
    if replacement = replace_into(into, collectable, rest),
      do: style({replacement, m, [enum | rest]}),
      else: node
  end

  # Map.new(Enum.map(enum, mapper)) => Map.new(enum, mapper)
  defp style(
         {{:., _, [{_, _, [collectable]}, :new]} = new, m, [{{:., _, [{_, _, [enum]}, :map]}, mm, [items, mapper]}]} =
           node
       )
       when collectable in [:Map, :Keyword, :MapSet] and enum in [:Enum, :Stream] do
    if Quokka.Config.inefficient_function_rewrites?(),
      do: {new, Keyword.put(mm, :line, m[:line]), [items, mapper]},
      else: node
  end

  # lhs |> Enum.into(%{}, ...) => lhs |> Map.new(...)
  defp style({:|>, meta, [lhs, {{:., _, [{_, _, [:Enum]}, :into]} = into, m, [collectable | rest]}]} = node) do
    if replacement = replace_into(into, collectable, rest),
      do: {:|>, meta, [lhs, {replacement, m, rest}]},
      else: node
  end

  for m <- [:Map, :Keyword] do
    # lhs |> Map/Keyword.merge(%{key: value}) => lhs |> Map/Keyword.put(key, value)
    defp style(
           {:|>, pm, [lhs, {{:., dm, [{_, _, [unquote(m)]} = module, :merge]}, m, [{:%{}, _, [{key, value}]}]}]} = node
         ) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:|>, pm, [lhs, {{:., dm, [module, :put]}, m, [key, value]}]},
        else: node
    end

    # lhs |> Map/Keyword.merge(key: value) => lhs |> Map/Keyword.put(key, value)
    defp style({:|>, pm, [lhs, {{:., dm, [{_, _, [unquote(m)]} = module, :merge]}, m, [[{key, value}]]}]} = node) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:|>, pm, [lhs, {{:., dm, [module, :put]}, m, [key, value]}]},
        else: node
    end

    # Map/Keyword.merge(lhs, %{key: value}) => Map/Keyword.put(lhs, key, value)
    defp style({{:., dm, [{_, _, [unquote(m)]} = module, :merge]}, m, [lhs, {:%{}, _, [{key, value}]}]} = node) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., dm, [module, :put]}, m, [lhs, key, value]},
        else: node
    end

    # Map/Keyword.merge(lhs, key: value) => Map/Keyword.put(lhs, key, value)
    defp style({{:., dm, [{_, _, [unquote(m)]} = module, :merge]}, m, [lhs, [{key, value}]]} = node) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., dm, [module, :put]}, m, [lhs, key, value]},
        else: node
    end

    # lhs |> Map/Keyword.drop([key]) => lhs |> Map/Keyword.delete(key)
    defp style({{:., dm, [{_, _, [unquote(m)]} = module, :drop]}, m, [{:__block__, _, [[{op, _, _} = key]]}]} = node)
         when op != :| do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., dm, [module, :delete]}, m, [key]},
        else: node
    end

    # Map/Keyword.drop(lhs, [one_key]) => Map.delete(lhs, one_key)
    defp style(
           {{:., dm, [{_, _, [unquote(m)]} = module, :drop]}, m, [lhs, {:__block__, _, [[{op, _, _} = key]]}]} = node
         )
         when op != :| do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., dm, [module, :delete]}, m, [lhs, key]},
        else: node
    end

    # Map/Keyword.get(lhs, key, nil) => Map/Keyword.get(lhs, key)
    defp style({{:., dm, [{_, _, [unquote(m)]} = module, :get]}, m, [lhs, key, {:__block__, _, [nil]}]}) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., dm, [module, :get]}, m, [lhs, key]},
        else: {{:., dm, [module, :get]}, m, [lhs, key, {:__block__, m, [nil]}]}
    end

    # lhs |> Map/Keyword.get(key, nil) => lhs |> Map/Keyword.get(key)
    defp style({:|>, pm, [lhs, {{:., dm, [{_, _, [unquote(m)]} = module, :get]}, m, [key, {:__block__, _, [nil]}]}]}) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:|>, pm, [lhs, {{:., dm, [module, :get]}, m, [key]}]},
        else: {:|>, pm, [lhs, {{:., dm, [module, :get]}, m, [key, {:__block__, m, [nil]}]}]}
    end
  end

  # Timex.now() => DateTime.utc_now()
  defp style({{:., dm, [{:__aliases__, am, [:Timex]}, :now]}, funm, []} = node) do
    if Quokka.Config.inefficient_function_rewrites?(),
      do: {{:., dm, [{:__aliases__, am, [:DateTime]}, :utc_now]}, funm, []},
      else: node
  end

  # Timex.today() => Date.utc_today()
  defp style({{:., dm, [{:__aliases__, am, [:Timex]}, :today]}, funm, []} = node) do
    if Quokka.Config.inefficient_function_rewrites?(),
      do: {{:., dm, [{:__aliases__, am, [:Date]}, :utc_today]}, funm, []},
      else: node
  end

  # {DateTime,NaiveDateTime,Time,Date}.compare(a, b) == :lt => {DateTime,NaiveDateTime,Time,Date}.before?(a, b)
  # {DateTime,NaiveDateTime,Time,Date}.compare(a, b) == :gt => {DateTime,NaiveDateTime,Time,Date}.after?(a, b)
  defp style(
         {:==, _, [{{:., dm, [{:__aliases__, am, [mod]}, :compare]}, funm, args}, {:__block__, _, [result]}]} = node
       )
       when mod in [:DateTime, :NaiveDateTime, :Time, :Date] and result in [:lt, :gt] do
    if Quokka.Config.inefficient_function_rewrites?() do
      fun = if result == :lt, do: :before?, else: :after?
      {{:., dm, [{:__aliases__, am, [mod]}, fun]}, funm, args}
    else
      node
    end
  end

  # assert Repo.one(query) => assert Repo.exists?(query)
  # refute Repo.one(query) => refute Repo.exists?(query)
  #
  # Skips the rewrite if the query might select something other than a struct (false, nil),
  # in which case return values of Repo.one/1 and Repo.exists?/1 are different
  defp style({assertion, am, [{{:., _, [{:__aliases__, _, _}, :one]}, _, _} = repo_one]} = node)
       when assertion in [:assert, :refute] do
    if Quokka.Config.inefficient_function_rewrites?() do
      {assertion, am, [repo_one_to_exists(repo_one)]}
    else
      node
    end
  end

  # assert query |> Repo.one() => assert query |> Repo.exists?()
  # refute query |> Repo.one() => refute query |> Repo.exists?()
  defp style({assertion, am, [{:|>, _, [_, {{:., _, [{:__aliases__, _, _}, :one]}, _, _}]} = repo_one]} = node)
       when assertion in [:assert, :refute] do
    if Quokka.Config.inefficient_function_rewrites?() do
      {assertion, am, [repo_one_to_exists(repo_one)]}
    else
      node
    end
  end

  # if Repo.one(query) do => if Repo.exists?(query) do
  defp style({:if, im, [condition, body]} = node) do
    if Quokka.Config.inefficient_function_rewrites?() do
      new_condition = rewrite_repo_one_in_conditional(condition)
      {:if, im, [new_condition, body]}
    else
      node
    end
  end

  # unless Repo.one(query) do => unless Repo.exists?(query) do
  defp style({:unless, um, [condition, body]} = node) do
    if Quokka.Config.inefficient_function_rewrites?() do
      new_condition = rewrite_repo_one_in_conditional(condition)
      {:unless, um, [new_condition, body]}
    else
      node
    end
  end

  # `Credo.Check.Readability.PreferImplicitTry`
  defp style({def, dm, [head, [{_, {:try, _, [try_children]}}]]}) when def in [:def, :defp],
    do: style({def, dm, [head, try_children]})

  # Remove parens from 0 arity funs (Credo.Check.Readability.ParenthesesOnZeroArityDefs)
  defp style({def, dm, [{fun, funm, []} | rest]} = node) when def in [:def, :defp] and is_atom(fun) do
    if Quokka.Config.zero_arity_parens?() == false,
      do: style({def, dm, [{fun, Keyword.delete(funm, :closing), nil} | rest]}),
      else: node
  end

  # Add parens to 0 arity funs (Credo.Check.Readability.ParenthesesOnZeroArityDefs)
  defp style({def, dm, [{fun, funm, nil} | rest]} = node) when def in [:def, :defp] and is_atom(fun) do
    if Quokka.Config.zero_arity_parens?() == true,
      do: {def, dm, [{fun, Keyword.put(funm, :closing, line: funm[:line]), []} | rest]},
      else: node
  end

  defp style({def, dm, [{fun, funm, params} | rest]}) when def in [:def, :defp],
    do: {def, dm, [{fun, funm, put_matches_on_right(params)} | rest]}

  # `Enum.reverse(foo) ++ bar` => `Enum.reverse(foo, bar)`
  defp style({:++, _, [{{:., _, [{_, _, [:Enum]}, :reverse]} = reverse, r_meta, [lhs]}, rhs]}),
    do: {reverse, r_meta, [lhs, rhs]}

  # `Map.new(Enum.group_by(enum, key_fun), fn {k, v} -> {k, length(v)} end)` => `Enum.frequencies_by(enum, key_fun)`
  defp style(
         {{:., _, [{:__aliases__, _, [:Map]}, :new]}, _,
          [{{:., dm, [{:__aliases__, _, [:Enum]} = enum, :group_by]}, gm, [_, _] = args}, mapper]} = node
       ) do
    if Quokka.Config.inefficient_function_rewrites?() and Style.group_counting_mapper?(mapper),
      do: {{:., dm, [enum, :frequencies_by]}, gm, args},
      else: node
  end

  # `Enum.sum(Enum.map(enum, mapper))` => `Enum.sum_by(enum, mapper)`
  # `Enum.product(Enum.map(enum, mapper))` => `Enum.product_by(enum, mapper)`
  # The same rewrite applies to a lazy Stream.map/2 input.
  defp style(
         {{:., dm, [{:__aliases__, am, [:Enum]}, aggregate]}, m,
          [{{:., _, [{:__aliases__, _, [mapper_module]}, :map]}, _, [enum, mapper]}]} = node
       )
       when aggregate in [:sum, :product] and mapper_module in [:Enum, :Stream] do
    if Quokka.Config.inefficient_function_rewrites?() and sum_product_by_available?() do
      aggregate_by = if aggregate == :sum, do: :sum_by, else: :product_by
      {{:., dm, [{:__aliases__, am, [:Enum]}, aggregate_by]}, m, [enum, mapper]}
    else
      node
    end
  end

  # `Enum.reduce(enum, 0, fn x, acc -> x + acc end)` => `Enum.sum(enum)`
  # Also folds richer reducers into the purpose-built `Enum`/`Map` function the reduction is really
  # performing (`Enum.sum_by`, `Enum.product_by`, `Map.new`, `Enum.count`, `Enum.map`)
  defp style({{:., dm, [{:__aliases__, am, [:Enum]}, :reduce]}, m, [enum, init, reducer]} = node) do
    case reduce_rewrite(init, reducer) do
      :sum -> {{:., dm, [{:__aliases__, am, [:Enum]}, :sum]}, m, [enum]}
      {module, name, new_reducer} -> {{:., dm, [{:__aliases__, am, module}, name]}, m, [enum, new_reducer]}
      :none -> node
    end
  end

  # `Enum.reduce(enum, fn x, acc -> x + acc end)` => `Enum.sum(enum)`
  # Enum.reduce/2 uses the first element as the accumulator; summing the rest is
  # equivalent to summing the whole enum.
  defp style({{:., dm, [{:__aliases__, am, [:Enum]}, :reduce]}, m, [enum, reducer]} = node) do
    if Quokka.Config.inefficient_function_rewrites?() and sum_reducer?(reducer),
      do: {{:., dm, [{:__aliases__, am, [:Enum]}, :sum]}, m, [enum]},
      else: node
  end

  # `enum |> Enum.reduce(0, fn x, acc -> x + acc end)` => `enum |> Enum.sum()`
  # Also folds the richer reducers handled by `simplify_reduce/2` (see the non-piped clause above).
  defp style({:|>, pm, [lhs, {{:., dm, [{:__aliases__, am, [:Enum]}, :reduce]}, m, [init, reducer]}]} = node) do
    case reduce_rewrite(init, reducer) do
      :sum -> {:|>, pm, [lhs, {{:., dm, [{:__aliases__, am, [:Enum]}, :sum]}, m, []}]}
      {module, name, new_reducer} -> {:|>, pm, [lhs, {{:., dm, [{:__aliases__, am, module}, name]}, m, [new_reducer]}]}
      :none -> node
    end
  end

  # `enum |> Enum.reduce(fn x, acc -> x + acc end)` => `enum |> Enum.sum()`
  defp style({:|>, pm, [lhs, {{:., dm, [{:__aliases__, am, [:Enum]}, :reduce]}, m, [reducer]}]} = node) do
    if Quokka.Config.inefficient_function_rewrites?() and sum_reducer?(reducer),
      do: {:|>, pm, [lhs, {{:., dm, [{:__aliases__, am, [:Enum]}, :sum]}, m, []}]},
      else: node
  end

  @literal_zero_pattern quote do: {:__block__, _, [0]}
  @enum_count_pattern quote do: {{:., var!(m), [{_, _, [:Enum]}, :count]}, _, [var!(enum)]}
  @enum_count_with_fn_pattern quote do: {{:., var!(m), [{_, _, [:Enum]}, :count]}, _, [var!(enum), var!(func)]}
  @length_pattern quote do: {:length, var!(m), [var!(enum)]}

  for {lhs, rhs} <- [
        # Enum.count(enum) == 0 => Enum.empty?(enum)
        {@enum_count_pattern, @literal_zero_pattern},
        # 0 == Enum.count(enum) => Enum.empty?(enum)
        {@literal_zero_pattern, @enum_count_pattern},
        # length(enum) == 0 => Enum.empty?(enum)
        {@length_pattern, @literal_zero_pattern},
        # 0 == length(enum) => Enum.empty?(enum)
        {@literal_zero_pattern, @length_pattern}
      ] do
    defp style({op, _, [unquote(lhs), unquote(rhs)]} = node) when op in [:==, :===] do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., m, [{:__aliases__, m, [:Enum]}, :empty?]}, m, [enum]},
        else: node
    end
  end

  for {lhs, rhs} <- [
        # Enum.count(enum, fn) == 0 => not Enum.any?(enum, fn)
        {@enum_count_with_fn_pattern, @literal_zero_pattern},
        # 0 == Enum.count(enum, fn) => not Enum.any?(enum, fn)
        {@literal_zero_pattern, @enum_count_with_fn_pattern}
      ] do
    defp style({op, _, [unquote(lhs), unquote(rhs)]} = node) when op in [:==, :===] do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:not, m, [{{:., m, [{:__aliases__, m, [:Enum]}, :any?]}, m, [enum, func]}]},
        else: node
    end
  end

  @pipe_to_length_pattern quote do: {:|>, var!(pm), [var!(lhs), {:length, var!(m), []}]}
  @pipe_to_count_pattern quote do: {:|>, var!(pm), [var!(lhs), {{:., var!(m), [{_, _, [:Enum]}, :count]}, _, []}]}
  @pipe_to_count_with_fn_pattern quote do:
                                         {:|>, var!(pm),
                                          [
                                            var!(lhs),
                                            {{:., var!(m), [{_, _, [:Enum]}, :count]}, _, [var!(func)]}
                                          ]}

  for {lhs, rhs} <- [
        # foo |> bar() |> length() == 0 => foo |> bar() |> Enum.empty?()
        {@pipe_to_length_pattern, @literal_zero_pattern},
        # 0 == foo |> bar() |> length() => foo |> bar() |> Enum.empty?()
        {@literal_zero_pattern, @pipe_to_length_pattern},
        # foo |> bar() |> Enum.count() == 0 => foo |> bar() |> Enum.empty?()
        {@pipe_to_count_pattern, @literal_zero_pattern},
        # 0 == foo |> bar() |> Enum.count() => foo |> bar() |> Enum.empty?()
        {@literal_zero_pattern, @pipe_to_count_pattern}
      ] do
    defp style({op, _, [unquote(lhs), unquote(rhs)]} = node) when op in [:==, :===] do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:|>, pm, [lhs, {{:., m, [{:__aliases__, m, [:Enum]}, :empty?]}, m, []}]},
        else: node
    end
  end

  for {lhs, rhs, op} <- [
        # foo |> bar() |> Enum.count(&my_fn/1) > 0 => foo |> bar() |> Enum.any?(&my_fn/1)
        {@pipe_to_count_with_fn_pattern, @literal_zero_pattern, :>},
        # 0 < foo |> bar() |> Enum.count(&my_fn/1) => foo |> bar() |> Enum.any?(&my_fn/1)
        {@literal_zero_pattern, @pipe_to_count_with_fn_pattern, :<},
        # foo |> bar() |> Enum.count(fn v -> length(v) end) != 0 => foo |> bar() |> Enum.any?(fn v -> length(v) end)
        {@pipe_to_count_with_fn_pattern, @literal_zero_pattern, :!=},
        # 0 != foo |> bar() |> Enum.count(fn v -> length(v) end) => foo |> bar() |> Enum.any?(fn v -> length(v) end)
        {@literal_zero_pattern, @pipe_to_count_with_fn_pattern, :!=}
      ] do
    defp style({unquote(op), _, [unquote(lhs), unquote(rhs)]} = node) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:|>, pm, [lhs, {{:., m, [{:__aliases__, m, [:Enum]}, :any?]}, m, [func]}]},
        else: node
    end
  end

  for {lhs, rhs, op} <- [
        # Enum.count(enum) > 0 => not Enum.empty?(enum)
        {@enum_count_pattern, @literal_zero_pattern, :>},
        # Enum.count(enum) != 0 => not Enum.empty?(enum)
        {@enum_count_pattern, @literal_zero_pattern, :!=},
        # 0 < Enum.count(enum) => not Enum.empty?(enum)
        {@literal_zero_pattern, @enum_count_pattern, :<},
        # 0 != Enum.count(enum) => not Enum.empty?(enum)
        {@literal_zero_pattern, @enum_count_pattern, :!=},
        # length(enum) > 0 => not Enum.empty?(enum)
        {@length_pattern, @literal_zero_pattern, :>},
        # length(enum) != 0 => not Enum.empty?(enum)
        {@length_pattern, @literal_zero_pattern, :!=},
        # 0 < length(enum) => not Enum.empty?(enum)
        {@literal_zero_pattern, @length_pattern, :<},
        # 0 != length(enum) => not Enum.empty?(enum)
        {@literal_zero_pattern, @length_pattern, :!=}
      ] do
    defp style({unquote(op), _, [unquote(lhs), unquote(rhs)]} = node) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {:not, m, [{{:., m, [{:__aliases__, m, [:Enum]}, :empty?]}, m, [enum]}]},
        else: node
    end
  end

  for {lhs, rhs, op} <- [
        # Enum.count(enum, fn) > 0 => Enum.any?(enum, fn)
        {@enum_count_with_fn_pattern, @literal_zero_pattern, :>},
        # Enum.count(enum, fn) != 0 => Enum.any?(enum, fn)
        {@enum_count_with_fn_pattern, @literal_zero_pattern, :!=},
        # 0 < Enum.count(enum, fn) => Enum.any?(enum, fn)
        {@literal_zero_pattern, @enum_count_with_fn_pattern, :<},
        # 0 != Enum.count(enum, fn) => Enum.any?(enum, fn)
        {@literal_zero_pattern, @enum_count_with_fn_pattern, :!=}
      ] do
    defp style({unquote(op), _, [unquote(lhs), unquote(rhs)]} = node) do
      if Quokka.Config.inefficient_function_rewrites?(),
        do: {{:., m, [{:__aliases__, m, [:Enum]}, :any?]}, m, [enum, func]},
        else: node
    end
  end

  # ARROW REWRITES
  # `with`, `for` left arrow - if only we could write something this trivial for `->`!
  defp style({:<-, cm, [lhs, rhs]}), do: {:<-, cm, [put_matches_on_right(lhs), rhs]}

  # there's complexity to `:->` due to `cond` also utilizing the symbol but with different semantics.
  # thus, we have to have a clause for each place that `:->` can show up
  # `with` elses
  defp style({{:__block__, _, [:else]} = else_, arrows}), do: {else_, rewrite_arrows(arrows)}

  defp style({:case, cm, [head, [{do_, arrows}]]}), do: {:case, cm, [head, [{do_, rewrite_arrows(arrows)}]]}

  defp style({:fn, m, arrows}), do: {:fn, m, rewrite_arrows(arrows)}

  defp style({:to_timeout, meta, [[{{:__block__, um, [unit]}, {:*, _, [left, right]}}]]} = node)
       when unit in [:day, :hour, :minute, :second, :millisecond] do
    [l, r] =
      Enum.map([left, right], fn
        {_, _, [x]} -> x
        _ -> nil
      end)

    {step, next_unit} =
      case unit do
        :day -> {7, :week}
        :hour -> {24, :day}
        :minute -> {60, :hour}
        :second -> {60, :minute}
        :millisecond -> {1000, :second}
      end

    if step in [l, r] do
      n = if l == step, do: right, else: left
      style({:to_timeout, meta, [[{{:__block__, um, [next_unit]}, n}]]})
    else
      node
    end
  end

  defp style({:to_timeout, meta, [[{{:__block__, um, [unit]}, {:__block__, tm, [n]}}]]} = node) do
    step_up =
      case {unit, n} do
        {:day, 7} -> :week
        {:hour, 24} -> :day
        {:minute, 60} -> :hour
        {:second, 60} -> :minute
        {:millisecond, 1000} -> :second
        _ -> nil
      end

    if step_up do
      {:to_timeout, meta, [[{{:__block__, um, [step_up]}, {:__block__, [token: "1", line: tm[:line]], [1]}}]]}
    else
      node
    end
  end

  # Rewrite &variable.(&1) to just the variable when the first argument is
  # a simple variable name, but not an anonymous function argument.
  #
  # Do this:
  #   &some_variable.(&1) => some_variable
  # But not:
  #   & &1.(&2) => &1 (totally invalid syntax)
  defp style({:&, meta, [{{:., dot_meta, [{var_name, _meta, _context} = var]}, fun_meta, [{:&, arg_meta, [arg_num]}]}]})
       when is_integer(arg_num) do
    if is_atom(var_name) and not anonymous_arg?(var_name) do
      var
    else
      {:&, meta, [{{:., dot_meta, [var]}, fun_meta, [{:&, arg_meta, [arg_num]}]}]}
    end
  end

  defp style({:&, meta, [{fun, fun_meta, [{:&, _, [arg_num]}]}]} = node) when is_integer(arg_num) do
    # Don't rewrite when the call target is an anonymous arg (e.g. `& &1.run(&2)`)
    # or a special form (e.g. `&<<&1>>`), neither of which can be expressed as a function capture.
    capture_target =
      case fun do
        name when is_atom(name) and name not in @special_forms ->
          {name, fun_meta, Elixir}

        {:., _, [{:&, _, [_]}, _method]} ->
          nil

        {:., dot_meta, [module, method]} ->
          {{:., dot_meta, [module, method]}, [no_parens: true] ++ Keyword.take(fun_meta, [:line]), []}

        _ ->
          nil
      end

    if capture_target && Quokka.Config.inefficient_function_rewrites?() do
      arity_meta = fun_meta |> Keyword.take([:line]) |> Keyword.put(:token, Integer.to_string(arg_num))
      arity_block = {:__block__, arity_meta, [arg_num]}

      div_meta = Keyword.take(fun_meta, [:line])

      {:&, meta, [{:/, div_meta, [capture_target, arity_block]}]}
    else
      node
    end
  end

  defp style(node), do: node

  # Collapses adjacent `String.{starts_with?,ends_with?,contains?}` checks in `or`/`||` chains while
  # preserving exact operator boundaries (`or` vs `||`) between non-merged operands so mixed chains
  # like `(x || y) or String.starts_with?(s, "a") or String.starts_with?(s, "b")` never change `||` to `or`.
  defp merge_string_affix_checks({op, _, [_, _]} = node) when op in [:or, :||] do
    {first, edges} = flatten_or(node, [])

    {merged_rev, changed?} =
      Enum.reduce(edges, {[{nil, nil, first}], false}, fn {edge_op, edge_meta, operand}, {acc, changed?} ->
        [{prev_op, prev_meta, prev} | rest] = acc

        with {fun, subject, searches} <- string_affix_check(operand),
             {^fun, prev_subject, prev_searches} <- string_affix_check(prev),
             true <- Style.without_meta(subject) == Style.without_meta(prev_subject) do
          {[{prev_op, prev_meta, combine_affix_check(prev, prev_searches ++ searches)} | rest], true}
        else
          _ -> {[{edge_op, edge_meta, operand} | acc], changed?}
        end
      end)

    if changed? do
      [{nil, nil, head} | tail] = Enum.reverse(merged_rev)
      Enum.reduce(tail, head, fn {edge_op, edge_meta, operand}, acc -> {edge_op, edge_meta, [acc, operand]} end)
    else
      node
    end
  end

  # Flattens the left spine of `or`/`||` in O(N) using an accumulator, preserving each edge's `{op, meta}`.
  # Same-operator right children (`a or (b or c)`) are associative and flattened; mixed-operator right
  # children (`a || (b or c)`) are only collapsed if the entire right subtree simplifies to a single
  # affix check (guaranteed boolean, safe to attach to the outer chain).
  defp flatten_or({op, m, [lhs, rhs]}, acc) when op in [:or, :||] do
    acc =
      case rhs do
        {^op, _, [_, _]} ->
          flatten_or_same(rhs, op, m, acc)

        {other_op, _, [_, _]} when other_op in [:or, :||] ->
          case collapse_affix_chain(rhs) do
            {:ok, single_check} -> [{op, m, single_check} | acc]
            :error -> [{op, m, rhs} | acc]
          end

        _ ->
          [{op, m, rhs} | acc]
      end

    flatten_or(lhs, acc)
  end

  defp flatten_or(first, acc), do: {first, acc}

  defp flatten_or_same({op, m, [lhs, rhs]}, op, outer_m, acc) do
    acc = flatten_or_same(rhs, op, m, acc)
    flatten_or_same(lhs, op, outer_m, acc)
  end

  defp flatten_or_same(node, op, m, acc), do: [{op, m, node} | acc]

  defp collapse_affix_chain(node) do
    if all_affix_checks?(node) do
      case merge_string_affix_checks(node) do
        {op, _, [_, _]} when op in [:or, :||] -> :error
        single -> {:ok, single}
      end
    else
      :error
    end
  end

  defp all_affix_checks?({op, _, [lhs, rhs]}) when op in [:or, :||],
    do: all_affix_checks?(lhs) and all_affix_checks?(rhs)

  defp all_affix_checks?(node), do: not is_nil(string_affix_check(node))

  # Returns `{fun, subject, search_nodes}` for a `String.starts_with?/2`, `String.ends_with?/2`, or
  # `String.contains?/2` call whose second argument is a string literal or a list of string
  # literals; `nil` otherwise.
  defp string_affix_check({{:., _, [{:__aliases__, _, [:String]}, fun]}, _, [subject, sought]})
       when fun in [:starts_with?, :ends_with?, :contains?] do
    case literal_searches(sought) do
      nil -> nil
      searches -> {fun, subject, searches}
    end
  end

  defp string_affix_check(_), do: nil

  defp literal_searches({:__block__, _, [string]} = node) when is_binary(string), do: [node]

  defp literal_searches({:__block__, _, [list]}) when is_list(list) do
    if Enum.all?(list, &match?({:__block__, _, [s]} when is_binary(s), &1)), do: list
  end

  defp literal_searches(_), do: nil

  # Rebuilds an affix-check call, reusing the original call's AST and replacing only its
  # second argument with the combined list of search literals.
  defp combine_affix_check({fun_dot, m, [subject, _sought]}, searches) do
    {fun_dot, m, [subject, {:__block__, m, [searches]}]}
  end

  # True when the name is something like :"&1" or :"&2"
  defp anonymous_arg?(name) when is_atom(name) do
    name
    |> to_string()
    |> String.starts_with?("&")
  end

  # Helper function to rewrite Repo.one calls in expressions
  defp rewrite_repo_one_in_conditional(ast) do
    # If the condition is a pattern match, don't rewrite any Repo.one calls inside it
    if is_pattern_match?(ast) do
      ast
    else
      Macro.prewalk(ast, &repo_one_to_exists/1)
    end
  end

  # Check if the AST represents a pattern match (assignment)
  defp is_pattern_match?({:=, _, _}), do: true
  defp is_pattern_match?(_), do: false

  # Repo.one(query) => Repo.exists?(query)
  # query |> Repo.one() => query |> Repo.exists?()
  #
  # Repo.one/1 returns whatever the query selects, which can be `false` or `nil` for a row that exists
  # (e.g. `select: u.is_admin`), in which case Repo.exists?/1 would return `true` instead. So we only
  # rewrite when we can see that the query returns whole schema structs, which are always truthy.
  defp repo_one_to_exists({{:., dm, [{:__aliases__, _, modules} = repo, :one]}, meta, [query | _] = args} = node) do
    if List.last(modules) == :Repo and selects_schema_structs?(query) do
      {{:., dm, [repo, :exists?]}, meta, args}
    else
      node
    end
  end

  defp repo_one_to_exists({:|>, pm, [query, {{:., dm, [{:__aliases__, _, modules} = repo, :one]}, meta, args}]} = node) do
    if List.last(modules) == :Repo and selects_schema_structs?(query) do
      {:|>, pm, [query, {{:., dm, [repo, :exists?]}, meta, args}]}
    else
      node
    end
  end

  defp repo_one_to_exists(node), do: node

  # Ecto.Query macros that don't change what a query selects
  @select_preserving_query_macros [
    :where,
    :or_where,
    :join,
    :order_by,
    :limit,
    :offset,
    :preload,
    :distinct,
    :first,
    :last
  ]

  # True when the query is a schema module (`User`), or is built from one with `from` and the macros above,
  # with no `select` or `select_merge`. Variables and other function calls may hide a `select`, so we can't
  # know what they return.
  defp selects_schema_structs?({:__aliases__, _, _}), do: true

  defp selects_schema_structs?({:|>, _, [query, {macro, m, args}]}) when is_list(args) do
    selects_schema_structs?({macro, m, [query | args]})
  end

  defp selects_schema_structs?({{:., _, [{:__aliases__, _, [:Ecto, :Query]}, macro]}, m, args}) do
    selects_schema_structs?({macro, m, args})
  end

  defp selects_schema_structs?({:from, _, [source | opts]}) do
    source = with {:in, _, [_binding, schema]} <- source, do: schema
    selects_schema_structs?(source) and Enum.all?(opts, &keyword_without_select?/1)
  end

  defp selects_schema_structs?({macro, _, [query | _]}) when macro in @select_preserving_query_macros do
    selects_schema_structs?(query)
  end

  defp selects_schema_structs?(_), do: false

  defp keyword_without_select?({:__block__, _, [opts]}), do: keyword_without_select?(opts)

  defp keyword_without_select?(opts) when is_list(opts) do
    not Enum.any?(opts, &match?({{:__block__, _, [key]}, _} when key in [:select, :select_merge], &1))
  end

  defp keyword_without_select?(_), do: false

  # True when the reducer function just sums its two arguments (in either order).
  # Matches `fn a, b -> a + b end`, `fn a, b -> b + a end`, `&(&1 + &2)`, `&(&2 + &1)`,
  # `&+/2`, and `&Kernel.+/2`.
  defp sum_reducer?({:fn, _, [{:->, _, [[{a, _, ca}, {b, _, cb}], {:+, _, [{x, _, cx}, {y, _, cy}]}]}]})
       when is_atom(a) and is_atom(b) and is_atom(x) and is_atom(y) and a != :_ and b != :_ and a != b do
    ({a, ca} == {x, cx} and {b, cb} == {y, cy}) or ({a, ca} == {y, cy} and {b, cb} == {x, cx})
  end

  defp sum_reducer?({:&, _, [{:+, _, [{:&, _, [n1]}, {:&, _, [n2]}]}]}) when is_integer(n1) and is_integer(n2),
    do: {n1, n2} in [{1, 2}, {2, 1}]

  defp sum_reducer?({:&, _, [{:/, _, [{:+, _, nil}, {:__block__, _, [2]}]}]}), do: true

  defp sum_reducer?({:&, _, [{:/, _, [{{:., _, [{:__aliases__, _, [:Kernel]}, :+]}, _, []}, {:__block__, _, [2]}]}]}),
    do: true

  defp sum_reducer?(_), do: false

  # Replace `Enum.reduce/3` whose reducer is an explicit `fn item, acc -> ... end` with a `Enum`/`Map` function
  defp simplify_reduce(init, {:fn, fn_meta, [{:->, arrow_meta, [[item, {acc, _, nil}], body]}]})
       when is_atom(acc) and acc != :_ do
    {stmts, last} = split_reduce_body(body)

    if !references_var?(stmts, acc) do
      rebuild = fn new_last -> {:fn, fn_meta, [{:->, arrow_meta, [[item], join_reduce_body(stmts, new_last)]}]} end
      classify_reduce(init, item, acc, stmts, last, rebuild)
    end
  end

  defp simplify_reduce(_init, _reducer), do: nil

  defp reduce_rewrite(init, reducer) do
    cond do
      not Quokka.Config.inefficient_function_rewrites?() ->
        :none

      match?({:__block__, _, [0]}, init) and sum_reducer?(reducer) ->
        :sum

      simplified = simplify_reduce(init, reducer) ->
        {{module, name}, new_reducer} = simplified
        {module, name, new_reducer}

      true ->
        :none
    end
  end

  # `Enum.reduce(enum, 0, fn item, acc -> acc + expr end)` => `Enum.sum_by(enum, fn item -> expr end)`
  # `Enum.reduce(enum, 1, fn item, acc -> acc * expr end)` => `Enum.product_by(enum, fn item -> expr end)`
  defp classify_reduce(init, item, acc, _stmts, {op, _, [a, b]}, rebuild) when op in [:+, :*] do
    {identity, enum_fn_name} = if op == :+, do: {0, :sum_by}, else: {1, :product_by}

    with true <- sum_product_by_available?(),
         true <- literal?(init, identity),
         {:ok, expr} <- extract_non_accumulator_operand(a, b, acc),
         false <- same_variable?(expr, item),
         false <- literal_constant?(expr) do
      {{[:Enum], enum_fn_name}, rebuild.(expr)}
    else
      _ -> nil
    end
  end

  # `Enum.reduce(enum, %{}, fn item, acc -> Map.put(acc, k, v) end)` => `Map.new(enum, fn item -> {k, v} end)`
  defp classify_reduce(
         init,
         _item,
         acc,
         _stmts,
         {{:., _, [{:__aliases__, _, [:Map]}, :put]}, call_meta, [{acc, _, nil}, key, value]},
         rebuild
       ) do
    with true <- map_empty?(init),
         false <- references_var?(key, acc),
         false <- references_var?(value, acc) do
      {{[:Map], :new}, rebuild.({:__block__, call_meta, [{key, value}]})}
    else
      _ -> nil
    end
  end

  # `Enum.reduce(enum, 0, fn item, acc -> if cond, do: acc + 1, else: acc end)`
  #   => `Enum.count(enum, fn item -> cond end)`
  defp classify_reduce(init, _item, acc, _stmts, {:if, _, [condition, branches]}, rebuild) do
    with true <- literal?(init, 0),
         false <- references_var?(condition, acc),
         true <- counts_by_one?(branches, acc) do
      {{[:Enum], :count}, rebuild.(condition)}
    else
      _ -> nil
    end
  end

  # `Enum.reduce(enum, [], fn item, acc -> acc ++ [expr] end)` => `Enum.map(enum, fn item -> expr end)`
  # Only the order-preserving append form; `[expr | acc]` needs an external `Enum.reverse` and is left alone.
  defp classify_reduce(init, _item, acc, _stmts, {:++, _, [{acc, _, nil}, appended]}, rebuild) do
    with true <- literal?(init, []),
         {:ok, expr} <- single_element(appended),
         false <- references_var?(expr, acc) do
      {{[:Enum], :map}, rebuild.(expr)}
    else
      _ -> nil
    end
  end

  defp classify_reduce(_init, _item, _acc, _stmts, _last, _rebuild), do: nil

  defp split_reduce_body({:__block__, _, statements}) when length(statements) > 1 do
    {Enum.drop(statements, -1), List.last(statements)}
  end

  defp split_reduce_body(expression), do: {[], expression}

  defp join_reduce_body([], last), do: last
  defp join_reduce_body(statements, last), do: {:__block__, [], statements ++ [last]}

  defp extract_non_accumulator_operand({acc, _, nil}, other, acc) do
    if references_var?(other, acc), do: :error, else: {:ok, other}
  end

  defp extract_non_accumulator_operand(other, {acc, _, nil}, acc) do
    if references_var?(other, acc), do: :error, else: {:ok, other}
  end

  defp extract_non_accumulator_operand(_a, _b, _acc), do: :error

  defp counts_by_one?([{{:__block__, _, [:do]}, do_branch}, {{:__block__, _, [:else]}, else_branch}], acc) do
    increments_by_one?(do_branch, acc) and match?({^acc, _, nil}, else_branch)
  end

  defp counts_by_one?(_branches, _acc), do: false

  defp increments_by_one?({:+, _, [{acc, _, nil}, {:__block__, _, [1]}]}, acc), do: true
  defp increments_by_one?({:+, _, [{:__block__, _, [1]}, {acc, _, nil}]}, acc), do: true
  defp increments_by_one?(_branch, _acc), do: false

  defp single_element({:__block__, _, [[element]]}), do: {:ok, element}
  defp single_element(_appended), do: :error

  defp literal?({:__block__, _, [value]}, value), do: true
  defp literal?(_node, _value), do: false

  defp map_empty?({:%{}, _, []}), do: true
  defp map_empty?(_node), do: false

  defp same_variable?({name, _, context1}, {name, _, context2})
       when is_atom(name) and is_atom(context1) and is_atom(context2), do: true

  defp same_variable?(_a, _b), do: false

  defp literal_constant?({:__block__, _, [_value]}), do: true
  defp literal_constant?(_expr), do: false

  defp sum_product_by_available?() do
    Version.match?(Quokka.Config.elixir_version(), ">= 1.18.0-dev")
  end

  # Recursively checks whether `var` is referenced anywhere in the AST.
  defp references_var?({var, _, context}, var) when is_atom(context), do: true

  # Shortcut when we know we can skip `meta` and don't want to iterate over it in
  # `when is_list(ast)`
  defp references_var?({head, _meta, args}, var) do
    references_var?(head, var) or references_var?(args, var)
  end

  defp references_var?(ast, var) when is_tuple(ast) do
    ast |> Tuple.to_list() |> references_var?(var)
  end

  defp references_var?(ast, var) when is_list(ast) do
    Enum.any?(ast, &references_var?(&1, var))
  end

  defp references_var?(_ast, _var), do: false

  defp replace_into({:., dm, [{_, am, _} = enum, _]}, collectable, rest) do
    case Quokka.Config.inefficient_function_rewrites?() and collectable do
      {{:., _, [{_, _, [mod]}, :new]}, _, []} when mod in [:Map, :Keyword, :MapSet] ->
        {:., dm, [{:__aliases__, am, [mod]}, :new]}

      {:%{}, _, []} ->
        {:., dm, [{:__aliases__, am, [:Map]}, :new]}

      {:__block__, _, [[]]} ->
        if Enum.empty?(rest), do: {:., dm, [enum, :to_list]}, else: {:., dm, [enum, :map]}

      _ ->
        nil
    end
  end

  defp rewrite_arrows(arrows) when is_list(arrows),
    do: Enum.map(arrows, fn {:->, m, [lhs, rhs]} -> {:->, m, [put_matches_on_right(lhs), rhs]} end)

  defp rewrite_arrows(macros_or_something_crazy_oh_no_abooort), do: macros_or_something_crazy_oh_no_abooort

  defp put_matches_on_right(ast) do
    Macro.prewalk(ast, fn
      # `_ = var ->` => `var ->`
      {:=, _, [{:_, _, nil}, var]} -> var
      # `var = _ ->` => `var ->`
      {:=, _, [var, {:_, _, nil}]} -> var
      # `var = *match*`  -> `*match -> var`
      {:=, m, [{_, _, nil} = var, match]} -> {:=, m, [match, var]}
      node -> node
    end)
  end

  defp delimit(token) do
    if Quokka.Config.exclude_nums_with_underscores?() and String.contains?(token, "_") do
      token
    else
      token |> String.to_charlist() |> remove_underscores([]) |> add_underscores([])
    end
  end

  defp remove_underscores([?_ | rest], acc), do: remove_underscores(rest, acc)
  defp remove_underscores([digit | rest], acc), do: remove_underscores(rest, [digit | acc])
  defp remove_underscores([], reversed_list), do: reversed_list

  defp add_underscores([a, b, c, d | rest], acc), do: add_underscores([d | rest], [?_, c, b, a | acc])

  defp add_underscores(reversed_list, acc), do: reversed_list |> Enum.reverse(acc) |> to_string()

  # Guard-specific rewrites for length/1 comparisons

  # Special case: is_list(enum) and length(enum) > 0 => is_list(enum) and enum != []
  defp style_guard({:and, m, [{:is_list, im, [enum]}, {:>, _, [{:length, _, [enum]}, {:__block__, _, [0]}]}]}),
    do: {:and, m, [{:is_list, im, [enum]}, {:!=, m, [enum, {:__block__, m, [[]]}]}]}

  defp style_guard({:and, m, [{:is_list, im, [enum]}, {:<, _, [{:__block__, _, [0]}, {:length, _, [enum]}]}]}),
    do: {:and, m, [{:is_list, im, [enum]}, {:!=, m, [{:__block__, m, [[]]}, enum]}]}

  # Special case: is_list(enum) and length(enum) != 0 => is_list(enum) and enum != []
  defp style_guard({:and, m, [{:is_list, im, [enum]}, {:!=, _, [{:length, _, [enum]}, {:__block__, _, [0]}]}]}),
    do: {:and, m, [{:is_list, im, [enum]}, {:!=, m, [enum, {:__block__, m, [[]]}]}]}

  defp style_guard({:and, m, [{:is_list, im, [enum]}, {:!=, _, [{:__block__, _, [0]}, {:length, _, [enum]}]}]}),
    do: {:and, m, [{:is_list, im, [enum]}, {:!=, m, [{:__block__, m, [[]]}, enum]}]}

  # Special case: is_list(enum) and length(enum) == 0 => is_list(enum) and enum == []
  defp style_guard({:and, m, [{:is_list, im, [enum]}, {:==, _, [{:length, _, [enum]}, {:__block__, _, [0]}]}]}),
    do: {:and, m, [{:is_list, im, [enum]}, {:==, m, [enum, {:__block__, m, [[]]}]}]}

  defp style_guard({:and, m, [{:is_list, im, [enum]}, {:==, _, [{:__block__, _, [0]}, {:length, _, [enum]}]}]}),
    do: {:and, m, [{:is_list, im, [enum]}, {:==, m, [{:__block__, m, [[]]}, enum]}]}

  # Basic rewrites when is_list is not already present
  # length(enum) == 0 => enum == []
  defp style_guard({:==, m, [{:length, _, [enum]}, {:__block__, _, [0]}]}), do: {:==, m, [enum, {:__block__, m, [[]]}]}

  defp style_guard({:==, m, [{:__block__, _, [0]}, {:length, _, [enum]}]}), do: {:==, m, [{:__block__, m, [[]]}, enum]}

  # length(enum) != 0 => is_list(enum) and enum != []
  defp style_guard({:!=, m, [{:length, _, [enum]}, {:__block__, _, [0]}]}),
    do: {:and, m, [{:is_list, m, [enum]}, {:!=, m, [enum, {:__block__, m, [[]]}]}]}

  defp style_guard({:!=, m, [{:__block__, _, [0]}, {:length, _, [enum]}]}),
    do: {:and, m, [{:is_list, m, [enum]}, {:!=, m, [{:__block__, m, [[]]}, enum]}]}

  # length(enum) > 0 => is_list(enum) and enum != []
  defp style_guard({:>, m, [{:length, _, [enum]}, {:__block__, _, [0]}]}),
    do: {:and, m, [{:is_list, m, [enum]}, {:!=, m, [enum, {:__block__, m, [[]]}]}]}

  defp style_guard({:<, m, [{:__block__, _, [0]}, {:length, _, [enum]}]}),
    do: {:and, m, [{:is_list, m, [enum]}, {:!=, m, [{:__block__, m, [[]]}, enum]}]}

  # Fallback - no transformation
  defp style_guard(node), do: node

  # Check if the current node is inside a guard clause
  defp in_guard?(zipper) do
    in_guard?(zipper, false)
  end

  defp in_guard?(nil, found?), do: found?

  defp in_guard?(zipper, found?) do
    case Zipper.node(zipper) do
      # Function definition with guard
      {:def, _, [{:when, _, _} | _]} -> true
      {:defp, _, [{:when, _, _} | _]} -> true
      # Guard expression itself
      {:when, _, _} -> true
      # Abort the search upward when we hit the beginning of a block
      {{:__block__, _, [:do]}, _} -> false
      # Continue searching up the tree
      _ -> in_guard?(Zipper.up(zipper), found?)
    end
  end
end
