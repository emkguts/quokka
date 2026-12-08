# Copyright 2024 Adobe. All rights reserved.
# Copyright 2025 SmartRent. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

defmodule Quokka.Style.Pipes do
  @moduledoc """
  Styles pipes! In particular, don't make pipe chains of only one pipe, and some persnickety pipe chain start stuff.

  Rewrites for the following Credo rules:

    * Credo.Check.Readability.BlockPipe
    * Credo.Check.Readability.OneArityFunctionInPipe
    * Credo.Check.Readability.OnePipePerLine
    * Credo.Check.Readability.PipeIntoAnonymousFunctions
    * Credo.Check.Readability.SinglePipe
    * Credo.Check.Refactor.FilterCount
    * Credo.Check.Refactor.MapInto
    * Credo.Check.Refactor.MapJoin
    * Credo.Check.Refactor.PipeChainStart, excluded_functions: ["from"]
  """

  @behaviour Quokka.Style

  alias Quokka.Style
  alias Quokka.Zipper

  require Quokka.Style

  @collectable [:Map, :Keyword, :MapSet]
  @enum [:Enum, :Stream]
  @uncapturable Enum.uniq(Keyword.keys(Kernel.SpecialForms.__info__(:macros)) ++ Keyword.keys(Kernel.__info__(:macros)))

  # most of these values were lifted directly from credo's pipe_chain_start.ex
  @literal [:__block__, :__aliases__, :unquote]
  @value_constructors [:%, :%{}, :.., :..//, :<<>>, :@, :{}, :^, :&, :fn, :from]
  @kernel_infix_ops [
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
    :<>
  ]
  @kernel_unary_ops [:-, :+, :!, :not]
  @kernel_ops @kernel_infix_ops ++ [:!, :not]
  @special_ops [:|||, :&&&, :<<<, :>>>, :<<~, :~>>, :<~, :~>, :<~>]
  @special_ops @literal ++ @value_constructors ++ @kernel_ops ++ @special_ops

  def run({{:|>, _, _}, _} = zipper, ctx) do
    case fix_pipe_start(zipper) do
      {{:|>, _, _}, _} = zipper ->
        statement_line = Style.statement_line(zipper)
        kernel_restricted? = Style.kernel_import_restricted?(zipper)

        {zipper, ctx} =
          Zipper.traverse(zipper, ctx, fn {node, meta}, ctx ->
            {node, ctx} = fix_pipe(node, ctx, statement_line, kernel_restricted?)
            {{maybe_break_one_pipe_per_line(node), meta}, ctx}
          end)

        zipper = if kernel_restricted?, do: zipper, else: maybe_fold_leading_kernel_ops(zipper, ctx.comments)

        case maybe_fold_two_step_infix(zipper, kernel_restricted?, ctx.comments) do
          {{:|>, _, [{:|>, _, _}, _]}, _} = chain_zipper ->
            {:cont, find_pipe_start(chain_zipper), ctx}

          # don't un-pipe into unquotes, as some expressions are only valid as pipes
          {{:|>, _, [_, {:unquote, _, [_]}]}, _} = single_pipe_unquote_zipper ->
            {:cont, single_pipe_unquote_zipper, ctx}

          # unpipe a single pipe zipper
          {{:|>, _, [{lhs_fun, _, _} = lhs, {fun, _, _} = rhs]}, _} = single_pipe_zipper ->
            if single_pipe_rewritable?(lhs_fun, fun) do
              {fun, rhs_meta, args} = rhs
              {_, lhs_meta, _} = lhs
              lhs_line = lhs_meta[:line]
              args = args || []
              # Every branch ends with the zipper being replaced with a function call
              # `lhs |> rhs(...args)` => `rhs(lhs, ...args)`
              # The differences are just figuring out what line number updates to make
              # in order to get the following properties:
              #
              # 1. write the function call on one line if reasonable
              # 2. keep comments well behaved (by doing meta line-number gymnastics)

              # if we see multiple `->`, there's no way we can online this
              # future heuristics would include finding multiple lines
              definitively_multiline? =
                Enum.any?(args, fn
                  {:fn, _, [{:->, _, _}, {:->, _, _} | _]} -> true
                  {:fn, _, [{:->, _, [_, _]}]} -> true
                  _ -> false
                end)

              if definitively_multiline? do
                # shift rhs up to hang out with lhs
                # 1   lhs
                # 2   |> fun(
                # 3     ...args...
                # n   )
                # =>
                # 1   fun(lhs
                # 2     ... args...
                # n-1 )

                # because there could be comments between lhs and rhs, or the dev may have a bunch of empty lines,
                # we need to calculate the distance between the two ("shift")
                rhs_line = rhs_meta[:line]
                shift = lhs_line - rhs_line
                {fun, meta, args} = Style.shift_line(rhs, shift)

                # Not going to lie, no idea why the `shift + 1` is correct but it makes tests pass ¯\_(ツ)_/¯
                rhs_max_line = Style.max_line(rhs)

                comments =
                  ctx.comments
                  |> Style.displace_comments(lhs_line..(rhs_line - 1)//1)
                  |> Style.shift_comments(rhs_line..rhs_max_line, shift + 1)

                {:cont, Zipper.replace(single_pipe_zipper, {fun, meta, [lhs | args]}), %{ctx | comments: comments}}
              else
                # try to get everything on one line.
                # formatter will kick it back to multiple if line-length doesn't accommodate
                case Zipper.up(single_pipe_zipper) do
                  # if the parent is an assignment, put it on the same line as the `=`
                  {{:=, am, [{_, vm, _} = var, _single_pipe]}, _} = assignment_parent ->
                    # 1 var =
                    # 2   lhs
                    # 3   |> rhs(...args)
                    # =>
                    # 1 var = rhs(lhs, ...args)
                    oneline_assignment = Style.set_line({:=, am, [var, {fun, rhs_meta, [lhs | args]}]}, vm[:line])
                    # skip so we don't re-traverse
                    {:cont, Zipper.replace(assignment_parent, oneline_assignment), ctx}

                  _ ->
                    # lhs
                    # |> rhs(...args)
                    # =>
                    # rhs(lhs, ...)
                    oneline_function_call = Style.set_line({fun, rhs_meta, [lhs | args]}, lhs_line)
                    {:cont, Zipper.replace(single_pipe_zipper, oneline_function_call), ctx}
                end
              end
            else
              {:cont, single_pipe_zipper, ctx}
            end

          # Handle cases where fix_pipe completely rewrites the pipe to a non-pipe node
          # e.g., DateTime.utc_now() |> DateTime.truncate(:second) => DateTime.utc_now(:second)
          other ->
            {:cont, other, ctx}
        end

      non_pipe ->
        {:cont, non_pipe, ctx}
    end
  end

  # Pipe into case: case foo |> bar() do ... end => foo |> bar() |> case do ... end
  def run({{:case, case_meta, [{:|>, _, _} = pipe_chain, clauses]}, _} = zipper, ctx) do
    if Quokka.Config.pipe_into_case?() do
      new_node = {:|>, [line: case_meta[:line]], [pipe_chain, {:case, case_meta, [clauses]}]}
      zipper |> Zipper.replace(new_node) |> run(ctx)
    else
      {:cont, zipper, ctx}
    end
  end

  # a(b |> c[, ...args])
  # The first argument to a function-looking node is a pipe.
  # Maybe pipe the whole thing?
  def run({{function_name, metadata, [{:|>, _, _} = pipe | args]}, _} = zipper, ctx) do
    parent =
      case Zipper.up(zipper) do
        {{parent, _, _}, _} -> parent
        _ -> nil
      end

    stringified = is_atom(function_name) && to_string(function_name)

    cond do
      # this is likely a macro
      # assert a |> b() |> c()
      !metadata[:closing] ->
        {:cont, zipper, ctx}

      # leave bools alone as they often read better coming first, like when prepended with `not`
      # [not ]is_nil(a |> b() |> c())
      stringified && (String.starts_with?(stringified, "is_") or String.ends_with?(stringified, "?")) ->
        {:cont, zipper, ctx}

      # string interpolation, module attribute assignment, or prettier bools with not
      parent in [:"::", :@, :not, :|>] ->
        {:cont, zipper, ctx}

      # double down on being good to exunit macros, and any other special ops
      # ..., do: assert(a |> b |> c)
      # not (a |> b() |> c())
      function_name in [:assert, :refute | @special_ops] ->
        {:cont, zipper, ctx}

      # Ignore explicitly excluded functions
      function_name in Quokka.Config.piped_function_exclusions() ->
        {:cont, zipper, ctx}

      # Ignore explicitly included functions that are part of another module, e.g. Repo.update
      alias_function_usage_to_existing_atom(function_name) in Quokka.Config.piped_function_exclusions() ->
        {:cont, zipper, ctx}

      # if a |> b() |> c(), do: ...
      Enum.any?(args, &Style.do_block?/1) ->
        {:cont, zipper, ctx}

      true ->
        zipper = Zipper.replace(zipper, {:|>, metadata, [pipe, {function_name, metadata, args}]})
        # it's possible this is a nested function call `c(b(a |> b))`, so we should walk up the tree for de-nesting
        zipper = Zipper.up(zipper) || zipper
        # recursion ensures we get those nested function calls and any additional pipes
        run(zipper, ctx)
    end
  end

  # DateTime.truncate(DateTime.utc_now(), precision) => DateTime.utc_now(precision)
  # NaiveDateTime.truncate(NaiveDateTime.utc_now(), precision) => NaiveDateTime.utc_now(precision)
  def run(
        {{{:., _dm, [{_, _, [mod]}, :truncate]}, _meta,
          [{{:., _, [{_, _, [mod]}, :utc_now]} = utc_now, utc_meta, []}, precision]}, _} = zipper,
        ctx
      )
      when mod in [:DateTime, :NaiveDateTime] do
    if Quokka.Config.utc_now_truncate?() do
      replacement = {utc_now, utc_meta, [precision]}
      {:cont, Zipper.replace(zipper, replacement), ctx}
    else
      {:cont, zipper, ctx}
    end
  end

  def run(zipper, ctx), do: {:cont, zipper, ctx}

  # Functions should look like this:     # {:., [line: 1], [{:__aliases__, [last: [line: 1], line: 1], [:Repo]}, :update]}
  defp alias_function_usage_to_existing_atom(
         {:., _metadata, [{:__aliases__, _more_metadata, modules}, function_name]} = _node
       ) do
    String.to_existing_atom("#{Enum.join(modules, ".")}.#{function_name}")
  rescue
    _ -> nil
  end

  defp alias_function_usage_to_existing_atom(_), do: nil

  defp maybe_fold_leading_kernel_ops({node, _} = zipper, comments) do
    case fold_leading_kernel_ops(node, comments) do
      ^node -> zipper
      folded -> Zipper.replace(zipper, folded)
    end
  end

  defp fold_leading_kernel_ops({:|>, pm, [lhs, {{:., _, [{_, _, [:Kernel]}, op]}, _, args} = rhs]} = pipe, comments)
       when op in @kernel_ops do
    case fold_leading_kernel_ops(lhs, comments) do
      {:|>, _, _} -> pipe
      folded_lhs -> fold_kernel_op({:|>, pm, [folded_lhs, rhs]}, folded_lhs, op, args, comments)
    end
  end

  defp fold_leading_kernel_ops(node, _comments), do: node

  # binary op: `lhs |> Kernel.op(rhs)` => `lhs op rhs`
  # Skip folding when `lhs` contains comments: wrapping a multiline commented expression in
  # parenthesized `(lhs op rhs) |> ...` causes Elixir's formatter to eject the comment on re-format.
  defp fold_kernel_op(pipe, {_, lhs_meta, _} = lhs, op, [rhs], comments) when op in @kernel_infix_ops do
    if has_comments_in_range?(comments, lhs_meta[:line], Style.max_line(lhs)) do
      pipe
    else
      maybe_set_line({op, [line: lhs_meta[:line]], [lhs, rhs]}, lhs_meta[:line], comments)
    end
  end

  # unary op: `lhs |> Kernel.op()` => `op lhs` (e.g. `a |> Kernel.-()` => `-a`)
  defp fold_kernel_op(pipe, {_, lhs_meta, _} = lhs, op, [], comments) when op in @kernel_unary_ops do
    if has_comments_in_range?(comments, lhs_meta[:line], Style.max_line(lhs)) do
      pipe
    else
      maybe_set_line({op, [line: lhs_meta[:line]], [lhs]}, lhs_meta[:line], comments)
    end
  end

  defp fold_kernel_op(pipe, _lhs, _op, _args, _comments), do: pipe

  defp maybe_fold_two_step_infix(
         {{:|>, _,
           [
             {:|>, _, [{lhs_fun, lhs_meta, _} = lhs, {fun, fun_meta, args}]},
             {{:., _, [{_, _, [:Kernel]}, op]}, _, [rhs]}
           ]}, _} = zipper,
         false,
         comments
       )
       when op in @kernel_infix_ops and lhs_fun != :|> do
    if terminal_pipe_chain?(zipper) and piped_functions_rewritable?(lhs_fun, fun) do
      line = lhs_meta[:line]
      fun_line = fun_meta[:line]

      lhs_for_call =
        if is_integer(fun_line) and line == Style.max_line(lhs),
          do: Style.set_line(lhs, fun_line),
          else: lhs

      function_call = {fun, fun_meta, [lhs_for_call | args || []]}
      Zipper.replace(zipper, maybe_set_line({op, [line: line], [function_call, rhs]}, line, comments))
    else
      zipper
    end
  end

  defp maybe_fold_two_step_infix(zipper, _kernel_restricted?, _comments), do: zipper

  # Only flatten line metadata when the folded expression contains no internal comments;
  # otherwise `Style.set_line` collapses multiline bodies and ejects their comments.
  defp maybe_set_line(node, line, comments) do
    if has_comments_in_range?(comments, line, Style.max_line(node)) do
      node
    else
      Style.set_line(node, line)
    end
  end

  defp has_comments_in_range?(comments, first_line, last_line) when is_integer(first_line) and is_integer(last_line) do
    Enum.any?(comments, &(&1.line >= first_line and &1.line <= last_line))
  end

  defp has_comments_in_range?(_comments, _first_line, _last_line), do: false

  defp terminal_pipe_chain?({pipe, _} = zipper) do
    case Zipper.up(zipper) do
      {{:|>, _, [^pipe, _]}, _} -> false
      _ -> true
    end
  end

  defp single_pipe_rewritable?(lhs_fun, fun) do
    Quokka.Config.single_pipe_flag?() and piped_functions_rewritable?(lhs_fun, fun)
  end

  defp piped_functions_rewritable?(lhs_fun, fun) do
    exclusions = Quokka.Config.piped_function_exclusions()

    lhs_fun not in exclusions and
      alias_function_usage_to_existing_atom(lhs_fun) not in exclusions and
      fun not in exclusions and
      alias_function_usage_to_existing_atom(fun) not in exclusions
  end

  defp fix_pipe_start({pipe, zmeta} = zipper) do
    {{:|>, pipe_meta, [lhs, rhs]}, _} = start_zipper = find_pipe_start({pipe, nil})

    if valid_pipe_start?(lhs) do
      zipper
    else
      {lhs_rewrite, new_assignment} = extract_start(lhs)

      {pipe, nil} =
        start_zipper
        |> Zipper.replace({:|>, pipe_meta, [lhs_rewrite, rhs]})
        |> Zipper.top()

      if new_assignment do
        # It's important to note that with this branch, we're no longer
        # focused on the pipe! We'll return to it in a future iteration of traverse_while
        {pipe, zmeta}
        |> Style.find_nearest_block()
        |> Zipper.insert_left(new_assignment)
        |> Zipper.left()
      else
        fix_pipe_start({pipe, zmeta})
      end
    end
  end

  defp find_pipe_start(zipper) do
    Zipper.find(zipper, fn
      {:|>, _, [{:|>, _, _}, _]} -> false
      {:|>, _, _} -> true
    end)
  end

  defp extract_start({fun, meta, [arg | args]} = lhs) do
    line = meta[:line]

    # is it a do-block macro style invocation?
    # if so, store the block result in a var and start the pipe w/ that
    if Enum.any?([arg | args], &match?([{{:__block__, _, [:do]}, _} | _], &1)) do
      # `block [foo] do ... end |> ...`
      # =======================>
      # block_result =
      #   block [foo] do
      #     ...
      #   end
      #
      # block_result
      # |> ...
      var_name =
        case fun do
          # unless will be rewritten to `if` statements in the Blocks Style
          :unless -> :if
          fun when is_atom(fun) -> fun
          {:., _, [{:__aliases__, _, _}, fun]} when is_atom(fun) -> fun
          _ -> "block"
        end

      variable = {:"#{var_name}_result", [line: line], nil}
      new_assignment = {:=, [line: line], [variable, lhs]}
      {variable, new_assignment}
    else
      # looks like it's just a normal function, so lift the first arg up into a new pipe
      # `foo(a, ...) |> ...` => `a |> foo(...) |> ...`
      arg =
        case arg do
          # If the first arg is a syntax-sugared kwl, we need to manually desugar it to cover all scenarios
          [{{:__block__, bm, _}, {:__block__, _, _}} | _] ->
            if bm[:format] == :keyword do
              {:__block__, [line: line, closing: [line: line]], [arg]}
            else
              arg
            end

          arg ->
            arg
        end

      {{:|>, [line: line], [arg, {fun, meta, args}]}, nil}
    end
  end

  # `pipe_chain(a, b, c)` generates the ast for `a |> b |> c`
  # the intention is to make it a little easier to see what the fix_pipe functions are matching on =)
  defmacrop pipe_chain(pm, a, b, c) do
    quote do: {:|>, _, [{:|>, unquote(pm), [unquote(a), unquote(b)]}, unquote(c)]}
  end

  # `lhs |> Enum.group_by(key_fun) |> Map.new(fn {k, v} -> {k, length(v)} end)` => `lhs |> Enum.frequencies_by(key_fun)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [:Enum]} = enum, :group_by]}, gm, [key_fun]},
           {{:., _, [{_, _, [:Map]}, :new]}, _, [mapper]}
         ) = node,
         ctx,
         statement_line,
         _kernel_restricted?
       ) do
    if Quokka.Config.inefficient_function_rewrites?() and Style.group_counting_mapper?(mapper) do
      comments = Style.move_comments_before(ctx.comments, mapper, statement_line)
      {{:|>, pm, [lhs, {{:., dm, [enum, :frequencies_by]}, gm, [key_fun]}]}, %{ctx | comments: comments}}
    else
      {node, ctx}
    end
  end

  # Don't rewrite bare `length/1` when `Kernel` imports are restricted (could be a local `length/1`)
  defp fix_pipe(
         pipe_chain(pm, lhs, {{:., _, [{_, _, [:Enum]}, :filter]}, _, [_]} = filter, {:length, lm, nil}),
         ctx,
         _statement_line,
         true
       ), do: {{:|>, pm, [{:|>, pm, [lhs, filter]}, {:length, lm, []}]}, ctx}

  defp fix_pipe(
         pipe_chain(_pm, _lhs, {{:., _, [{_, _, [:Enum]}, :filter]}, _, [_]}, {:length, _, []}) = node,
         ctx,
         _statement_line,
         true
       ), do: {node, ctx}

  # Don't rewrite operator captures inside `then/2` to `Kernel.op` when `Kernel` imports are restricted
  # (the operator may resolve to a local/custom override rather than `Kernel.op`).
  defp fix_pipe({:|>, _, [_, {:then, _, [{:&, _, [{fun, _, _}]}]}]} = node, ctx, _statement_line, true)
       when fun in @special_ops, do: {node, ctx}

  defp fix_pipe(node, ctx, _statement_line, kernel_restricted?) do
    {fix_pipe(node, ctx.comments, kernel_restricted?), ctx}
  end

  defp fix_pipe(node, comments, kernel_restricted?) do
    case fix_pipe(node) do
      {:|>, _pm, [_lhs, {{:., _, [{_, _, [:Kernel]}, op]}, _, _args}]} = pipe
      when op in @kernel_ops and not kernel_restricted? ->
        fold_leading_kernel_ops(pipe, comments)

      rewritten ->
        rewritten
    end
  end

  # a |> fun => a |> fun()
  # recurses so that other rewrites see the parenthesized call in a single pass
  defp fix_pipe({:|>, m, [lhs, {fun, m2, nil}]}), do: fix_pipe({:|>, m, [lhs, {fun, m2, []}]})

  # a |> then(&fun(&1, d)) |> c => a |> fun(d) |> c()
  defp fix_pipe({:|>, m, [lhs, {:then, _, [{:&, _, [{fun, m2, [{:&, _, _} | args]}]}]}]} = pipe) do
    rewrite = {fun, m2, args}

    # if `&1` is referenced more than once, we have to continue using `then`
    cond do
      rewrite |> Zipper.zip() |> Zipper.any?(&match?({:&, _, _}, &1)) ->
        pipe

      fun in @special_ops ->
        # we only rewrite unary/infix operators if they're in the Kernel namespace.
        # everything else stays as-is in the `then/2` because we can't know what module they're from
        if fun in @kernel_ops,
          # recurse so that a `Kernel.op` landing at the start of the pipe gets folded into an
          # inline expression (e.g. `a |> Kernel.++(b)` => `a ++ b`)
          do: fix_pipe({:|>, m, [lhs, {{:., m2, [{:__aliases__, m2, [:Kernel]}, fun]}, m2, args}]}),
          else: pipe

      true ->
        {:|>, m, [lhs, rewrite]}
    end
  end

  # a |> then(&fun/1) |> c => a |> fun() |> c()
  # recurses to add the `()` to `fun` as it gets unwound
  defp fix_pipe({:|>, m, [lhs, {:then, _, [{:&, _, [{:/, _, [{_, _, nil} = fun, {:__block__, _, [1]}]}]}]}]}),
    do: fix_pipe({:|>, m, [lhs, fun]})

  # Credo.Check.Readability.PipeIntoAnonymousFunctions
  # rewrite anonymous function invocation to use `then/2`
  # `a |> (& &1).() |> c()` => `a |> then(& &1) |> c()`
  defp fix_pipe({:|>, m, [lhs, {{:., m2, [{anon_fun, _, _}] = fun}, _, []}]}) when anon_fun in [:&, :fn],
    do: {:|>, m, [lhs, {:then, m2, fun}]}

  # `DateTime.utc_now() |> DateTime.truncate(precision)` => `DateTime.utc_now(precision)`
  # `NaiveDateTime.utc_now() |> NaiveDateTime.truncate(precision)` => `NaiveDateTime.utc_now(precision)`
  defp fix_pipe(
         {:|>, _pm,
          [
            {{:., _, [{_, _, [mod]}, :utc_now]} = utc_now, meta, []},
            {{:., _, [{_, _, [mod]}, :truncate]}, _, [precision]}
          ]} = node
       )
       when mod in [:DateTime, :NaiveDateTime] do
    if Quokka.Config.utc_now_truncate?() do
      {utc_now, meta, [precision]}
    else
      node
    end
  end

  # `lhs |> Enum.reverse() |> Enum.concat(enum)` => `lhs |> Enum.reverse(enum)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., _, [{_, _, [:Enum]}, :reverse]} = reverse, meta, []},
           {{:., _, [{_, _, [:Enum]}, :concat]}, _, [enum]}
         )
       ) do
    {:|>, pm, [lhs, {reverse, [line: meta[:line]], [enum]}]}
  end

  # `lhs |> Enum.filter(fun) |> List.first([default])` => `lhs |> Enum.find([default], fun)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [:Enum]} = enum, :filter]}, meta, [fun]},
           {{:., _, [{_, _, [:List]}, :first]}, _, default}
         )
       ) do
    line = meta[:line]
    {:|>, pm, [lhs, {{:., dm, [enum, :find]}, [line: line], Style.set_line(default, line) ++ [fun]}]}
  end

  # `lhs |> Enum.reverse() |> Kernel.++(enum)` => `lhs |> Enum.reverse(enum)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., _, [{_, _, [:Enum]}, :reverse]} = reverse, meta, []},
           {{:., _, [{_, _, [:Kernel]}, :++]}, _, [enum]}
         )
       ) do
    {:|>, pm, [lhs, {reverse, [line: meta[:line]], [enum]}]}
  end

  # `lhs |> Enum.filter(filterer) |> length()` => `lhs |> Enum.count(filterer)`
  # `lhs |> Enum.filter(filterer) |> Kernel.length()` => `lhs |> Enum.count(filterer)`
  defp fix_pipe(pipe_chain(pm, lhs, {{:., dm, [{_, _, [:Enum]} = enum, :filter]}, meta, [filterer]}, {length, _, []}))
       when Style.is_length(length) do
    {:|>, pm, [lhs, {{:., dm, [enum, :count]}, [line: meta[:line]], [filterer]}]}
  end

  # `lhs |> Enum.filter(filterer) |> Enum.count()` => `lhs |> Enum.count(filterer)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., _, [{_, _, [mod]}, :filter]}, meta, [filterer]},
           {{:., _, [{_, _, [:Enum]}, :count]} = count, _, []}
         )
       )
       when mod in @enum do
    {:|>, pm, [lhs, {count, [line: meta[:line]], [filterer]}]}
  end

  # `lhs |> Enum.drop(offset) |> Enum.take(count)` => `lhs |> Enum.slice(offset, count)`
  # Only rewrites when both args are non-negative integer literals — a negative value passed to
  # `Enum.drop` / `Enum.take` operates from the end of the enum, which `Enum.slice/3` does not
  # support, so variables (which may hold negative values at runtime) are left alone.
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [:Enum]} = enum, :drop]}, meta, [{:__block__, _, [offset]}]},
           {{:., _, [{_, _, [:Enum]}, :take]}, _, [{:__block__, _, [count]}]}
         )
       )
       when is_integer(offset) and is_integer(count) and offset >= 0 and count >= 0 do
    slice = Style.set_line({{:., dm, [enum, :slice]}, meta, [offset, count]}, meta[:line])
    {:|>, pm, [lhs, slice]}
  end

  # `lhs |> Stream.map(fun) |> Stream.run()` => `lhs |> Enum.each(fun)`
  # `lhs |> Stream.each(fun) |> Stream.run()` => `lhs |> Enum.each(fun)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{a, am, [:Stream]}, map_or_each]}, fm, fa},
           {{:., _, [{_, _, [:Stream]}, :run]}, _, []}
         )
       )
       when map_or_each in [:map, :each] do
    {:|>, pm, [lhs, {{:., dm, [{a, am, [:Enum]}, :each]}, fm, fa}]}
  end

  # `lhs |> Enum.map(mapper) |> Enum.join(joiner)` => `lhs |> Enum.map_join(joiner, mapper)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [mod]}, :map]}, em, map_args},
           {{:., _, [{_, _, [:Enum]} = enum, :join]}, _, join_args}
         )
       )
       when mod in @enum do
    rhs = {{:., dm, [enum, :map_join]}, em, Style.set_line(join_args, dm[:line]) ++ map_args}
    {:|>, pm, [lhs, rhs]}
  end

  # `lhs |> Enum.zip(other) |> Enum.map(fn {a, b} -> f(a, b) end)` => `lhs |> Enum.zip_with(other, &f/2)`
  # `lhs |> Enum.zip(other) |> Enum.map(fn {a, b} -> body end)` => `lhs |> Enum.zip_with(other, fn a, b -> body end)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., _, [{_, _, [:Enum]}, :zip]}, _, [other]},
           {{:., dm, [{_, _, [:Enum]} = enum, :map]}, mm, [{:fn, fn_meta, arrows}]}
         ) = node
       ) do
    with true <- Quokka.Config.inefficient_function_rewrites?(),
         {:ok, arrows} <- untuple_zip_arrows(arrows) do
      zipper_fun = zip_with_capture(arrows, fn_meta) || {:fn, fn_meta, arrows}
      other = Style.set_line(other, dm[:line])
      {:|>, pm, [lhs, {{:., dm, [enum, :zip_with]}, mm, [other, zipper_fun]}]}
    else
      _ -> node
    end
  end

  # `map |> Map.values() |> Enum.sum_by(mapper)`
  #   => `map |> Enum.sum_by(fn {_, value} -> mapper.(value) end)`
  # The same applies to Enum.product_by/2.
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [:Map]}, :values]}, values_meta, []},
           {{:., _, [{_, _, [:Enum]} = enum, aggregate_by]}, _, [mapper]}
         ) = node
       )
       when aggregate_by in [:sum_by, :product_by] do
    if Quokka.Config.inefficient_function_rewrites?() and safely_closable_mapper?(mapper) do
      mapper = map_value_mapper(mapper, values_meta)
      {:|>, pm, [lhs, {{:., dm, [enum, aggregate_by]}, values_meta, [mapper]}]}
    else
      node
    end
  end

  # `list |> Enum.map(mapper) |> Enum.sum()` => `list |> Enum.sum_by(mapper)`
  # `list |> Enum.map(mapper) |> Enum.product()` => `list |> Enum.product_by(mapper)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [mod]}, :map]}, em, [mapper]},
           {{:., _, [{_, _, [:Enum]} = enum, aggregate]}, _, []}
         ) = node
       )
       when mod in @enum and aggregate in [:sum, :product] do
    if Quokka.Config.inefficient_function_rewrites?() and
         Version.match?(Quokka.Config.elixir_version(), ">= 1.18.0-dev") do
      aggregate_by = if aggregate == :sum, do: :sum_by, else: :product_by
      # Recurse so a preceding Map.values/1 can be folded into the new callback
      # during the same pre-order traversal.
      fix_pipe({:|>, pm, [lhs, {{:., dm, [enum, aggregate_by]}, em, [mapper]}]})
    else
      node
    end
  end

  for m <- [:Map, :Keyword] do
    # `lhs |> Map/Keyword.delete(key1) |> Map/Keyword.delete(key2)` => `lhs |> Map/Keyword.drop([key1, key2])`
    defp fix_pipe(
           pipe_chain(
             pm,
             lhs,
             {{:., dm, [{_, _, [unquote(m)]}, :delete]}, meta, [key1]},
             {{:., _, [{_, _, [unquote(m)]}, :delete]}, _, [key2]}
           ) = node
         ) do
      if Quokka.Config.inefficient_function_rewrites?() do
        keys = {:__block__, meta, [[key1, key2]]}
        drop_call = {{:., dm, [{:__aliases__, dm, [unquote(m)]}, :drop]}, meta, [keys]}
        # recurse to handle the case of Map/Keyword.delete followed by Map/Keyword.drop
        fix_pipe({:|>, pm, [lhs, drop_call]})
      else
        node
      end
    end

    # `lhs |> Map/Keyword.delete(key1) |> Map/Keyword.drop([key2, key3])` => `lhs |> Map/Keyword.drop([key1, key2, key3])`
    defp fix_pipe(
           pipe_chain(
             pm,
             lhs,
             {{:., dm, [{_, _, [unquote(m)]}, :delete]}, meta, [key1]},
             {{:., _, [{_, _, [unquote(m)]}, :drop]}, _, [{:__block__, _, [existing_keys]}]}
           ) = node
         ) do
      if Quokka.Config.inefficient_function_rewrites?() do
        keys = {:__block__, meta, [[key1 | existing_keys]]}
        drop_call = {{:., dm, [{:__aliases__, dm, [unquote(m)]}, :drop]}, meta, [keys]}
        # recursively continue simplifying Map/Keyword.delete or Map/Keyword.drop chains
        fix_pipe({:|>, pm, [lhs, drop_call]})
      else
        node
      end
    end

    # `lhs |> Map/Keyword.drop([key1, key2]) |> Map/Keyword.delete(key3)` => `lhs |> Map/Keyword.drop([key1, key2, key3])`
    defp fix_pipe(
           pipe_chain(
             pm,
             lhs,
             {{:., dm, [{_, _, [unquote(m)]}, :drop]}, meta, [{:__block__, _, [existing_keys]}]},
             {{:., _, [{_, _, [unquote(m)]}, :delete]}, _, [key3]}
           ) = node
         ) do
      if Quokka.Config.inefficient_function_rewrites?() do
        keys = {:__block__, meta, [existing_keys ++ [key3]]}
        drop_call = {{:., dm, [{:__aliases__, dm, [unquote(m)]}, :drop]}, meta, [keys]}
        # recursively continue simplifying Map/Keyword.delete or Map/Keyword.drop chains
        fix_pipe({:|>, pm, [lhs, drop_call]})
      else
        node
      end
    end

    # `lhs |> Map/Keyword.drop([key1, key2]) |> Map/Keyword.drop([key3, key4])` => `lhs |> Map/Keyword.drop([key1, key2, key3, key4])`
    defp fix_pipe(
           pipe_chain(
             pm,
             lhs,
             {{:., dm, [{_, _, [unquote(m)]}, :drop]}, meta, [{:__block__, _, [existing_keys1]}]},
             {{:., _, [{_, _, [unquote(m)]}, :drop]}, _, [{:__block__, _, [existing_keys2]}]}
           ) = node
         ) do
      if Quokka.Config.inefficient_function_rewrites?() do
        keys = {:__block__, meta, [existing_keys1 ++ existing_keys2]}
        drop_call = {{:., dm, [{:__aliases__, dm, [unquote(m)]}, :drop]}, meta, [keys]}
        # recursively continue simplifying Map/Keyword.delete or Map/Keyword.drop chains
        fix_pipe({:|>, pm, [lhs, drop_call]})
      else
        node
      end
    end
  end

  # `lhs |> Enum.map(mapper) |> Enum.into(empty_map)` => `lhs |> Map.new(mapper)`
  # or
  # `lhs |> Enum.map(mapper) |> Enum.into(collectable)` => `lhs |> Enum.into(collectable, mapper)
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., dm, [{_, _, [mod]}, :map]}, em, [mapper]},
           {{:., _, [{_, _, [:Enum]}, :into]} = into, _, [collectable]}
         ) = node
       )
       when mod in @enum do
    if Quokka.Config.inefficient_function_rewrites?() do
      rhs =
        case collectable do
          {{:., _, [{_, _, [mod]}, :new]}, _, []} when mod in @collectable ->
            {{:., dm, [{:__aliases__, dm, [mod]}, :new]}, em, [mapper]}

          {:%{}, _, []} ->
            {{:., dm, [{:__aliases__, dm, [:Map]}, :new]}, em, [mapper]}

          _ ->
            {into, m, [collectable]} = Style.set_line({into, em, [collectable]}, dm[:line])
            {into, m, [collectable, mapper]}
        end

      {:|>, pm, [lhs, rhs]}
    else
      node
    end
  end

  # `lhs |> Enum.map(mapper) |> Map.new()` => `lhs |> Map.new(mapper)`
  defp fix_pipe(
         pipe_chain(
           pm,
           lhs,
           {{:., _, [{_, _, [enum]}, :map]}, em, [mapper]},
           {{:., _, [{_, _, [mod]}, :new]} = new, _, []}
         ) = node
       )
       when mod in @collectable and enum in @enum do
    if Quokka.Config.inefficient_function_rewrites?(),
      do: {:|>, pm, [lhs, {Style.set_line(new, em[:line]), em, [mapper]}]},
      else: node
  end

  # When a `Kernel` operator is the first function in a pipe, fold it back into an inline
  # expression so it serves as the chain's start rather than an awkward `Kernel.op(...)` call:
  #
  #     foo
  #     |> Kernel.||(bar)
  #     |> Enum.map(...)
  #
  # becomes
  #
  #     (foo || bar)
  #     |> Enum.map(...)
  #
  defp fix_pipe({:|>, meta, [_, {{:., dot_meta, [{:__aliases__, _, [:Map]} = mod, :put]}, call_meta, [_, _]}]} = node) do
    {base, entries} = collect_map_puts(node, [])

    if Quokka.Config.inefficient_function_rewrites?() and length(entries) >= 2 and
         Enum.uniq_by(entries, fn {{:__block__, _, [key]}, _} -> key end) == entries do
      map = {:%{}, [line: meta[:line]], entries}
      {:|>, meta, [base, {{:., dot_meta, [mod, :merge]}, call_meta, [map]}]}
    else
      node
    end
  end

  defp fix_pipe(node), do: node

  defp collect_map_puts(
         {:|>, _, [lhs, {{:., _, [{:__aliases__, _, [:Map]}, :put]}, _, [{:__block__, key_meta, [key]}, value]}]},
         entries
       )
       when is_atom(key) do
    key_ast = {:__block__, Keyword.put(key_meta, :format, :keyword), [key]}

    # Bracketless keyword arguments need explicit brackets when moved into a map value.
    value =
      if is_list(value),
        do: {:__block__, [line: key_meta[:line], closing: [line: key_meta[:line]]], [value]},
        else: value

    collect_map_puts(lhs, [{key_ast, value} | entries])
  end

  defp collect_map_puts(node, entries), do: {node, entries}

  defp untuple_zip_arrows(arrows) do
    arrows = Enum.map(arrows, &untuple_zip_arrow/1)
    if :error in arrows, do: :error, else: {:ok, arrows}
  end

  defp untuple_zip_arrow({:->, am, [[{:when, wm, [{:__block__, _, [{a, b}]} | guards]}], body]}),
    do: {:->, am, [[{:when, wm, [a, b | guards]}], body]}

  defp untuple_zip_arrow({:->, am, [[{:__block__, _, [{a, b}]}], body]}), do: {:->, am, [[a, b], body]}
  defp untuple_zip_arrow(_arrow), do: :error

  defp zip_with_capture([{:->, _, [[{a, _, ac}, {b, _, bc}], {fun, fun_meta, [{a, _, ac2}, {b, _, bc2}]}]}], fn_meta)
       when a != b and is_atom(a) and is_atom(b) and is_atom(ac) and is_atom(bc) and is_atom(ac2) and is_atom(bc2) do
    capture_target =
      case fun do
        name when is_atom(name) ->
          if name not in @uncapturable and not Macro.operator?(name, 2), do: {name, fun_meta, nil}

        {:., dot_meta, [{:__aliases__, _, _} = module, name]} when is_atom(name) ->
          {{:., dot_meta, [module, name]}, [no_parens: true] ++ Keyword.take(fun_meta, [:line]), []}

        _ ->
          nil
      end

    if capture_target do
      line_meta = Keyword.take(fn_meta, [:line])
      arity = {:__block__, Keyword.put(line_meta, :token, "2"), [2]}
      {:&, line_meta, [{:/, line_meta, [capture_target, arity]}]}
    end
  end

  defp zip_with_capture(_arrows, _fn_meta), do: nil

  defp safely_closable_mapper?({name, _, context}) when is_atom(name) and (is_atom(context) or is_nil(context)),
    do: true

  defp safely_closable_mapper?({:&, _, _}), do: true
  defp safely_closable_mapper?({:fn, _, _}), do: true
  defp safely_closable_mapper?(_), do: false

  defp map_value_mapper({:fn, fn_meta, arrows} = mapper, meta) do
    case map_value_arrows(arrows, meta) do
      {:ok, arrows} -> {:fn, fn_meta, arrows}
      :error -> wrap_map_value_mapper(mapper, meta)
    end
  end

  defp map_value_mapper(mapper, meta), do: wrap_map_value_mapper(mapper, meta)

  defp wrap_map_value_mapper(mapper, meta) do
    line_meta = Keyword.take(meta, [:line])
    value = {fresh_value_name(mapper), line_meta, nil}
    pattern = map_entry_pattern(value, line_meta)
    body = call_mapper(mapper, value, line_meta)

    {:fn, line_meta, [{:->, line_meta, [[pattern], body]}]}
  end

  defp map_value_arrows(arrows, fallback_meta) do
    Enum.reduce_while(arrows, {:ok, []}, fn
      {:->, arrow_meta, [[argument], body]}, {:ok, mapped} ->
        argument = map_value_argument(argument, fallback_meta)
        {:cont, {:ok, [{:->, arrow_meta, [[argument], body]} | mapped]}}

      _arrow, _mapped ->
        {:halt, :error}
    end)
    |> case do
      {:ok, mapped} -> {:ok, Enum.reverse(mapped)}
      :error -> :error
    end
  end

  defp map_value_argument({:when, meta, [argument | guards]}, fallback_meta) do
    {:when, meta, [map_value_argument(argument, fallback_meta) | guards]}
  end

  defp map_value_argument(argument, fallback_meta) do
    line_meta =
      case argument do
        {_, meta, _} when is_list(meta) -> Keyword.take(meta, [:line])
        _ -> Keyword.take(fallback_meta, [:line])
      end

    map_entry_pattern(argument, line_meta)
  end

  defp map_entry_pattern(value, line_meta) do
    tuple = {{:_, line_meta, nil}, value}
    tuple_meta = Keyword.put(line_meta, :closing, line_meta)

    {:__block__, tuple_meta, [tuple]}
  end

  # Inline one-argument expression captures, producing `value.amount` rather
  # than the noisier `(& &1.amount).(value)`.
  defp call_mapper({:&, _, [{:/, _, [{name, call_meta, context}, {:__block__, _, [1]}]}]}, value, _meta)
       when is_atom(name) and (is_atom(context) or is_nil(context)), do: {name, call_meta, [value]}

  defp call_mapper({:&, _, [{:/, _, [{remote, call_meta, []}, {:__block__, _, [1]}]}]}, value, _meta),
    do: {remote, Keyword.delete(call_meta, :no_parens), [value]}

  defp call_mapper({:&, _, [body]} = mapper, value, meta) do
    if capture_arity(body) == 1 do
      Macro.prewalk(body, fn
        {:&, _, [1]} -> value
        node -> node
      end)
    else
      invoke_mapper(mapper, value, meta)
    end
  end

  defp call_mapper(mapper, value, meta), do: invoke_mapper(mapper, value, meta)

  defp invoke_mapper(mapper, value, meta), do: {{:., meta, [mapper]}, meta, [value]}

  defp capture_arity(body) do
    {_body, arity} =
      Macro.prewalk(body, 0, fn
        {:&, _, [index]} = node, arity when is_integer(index) -> {node, max(index, arity)}
        node, arity -> {node, arity}
      end)

    arity
  end

  defp fresh_value_name(mapper) do
    {_mapper, used_names} =
      Macro.prewalk(mapper, MapSet.new(), fn
        {name, _, context} = node, names when is_atom(name) and (is_atom(context) or is_nil(context)) ->
          {node, MapSet.put(names, name)}

        node, names ->
          {node, names}
      end)

    Stream.iterate(0, &(&1 + 1))
    |> Enum.find_value(fn
      0 ->
        if :value not in used_names, do: :value

      suffix ->
        candidate = :"value#{suffix + 1}"
        if candidate not in used_names, do: candidate
    end)
  end

  # Credo.Check.Readability.OnePipePerLine
  defp maybe_break_one_pipe_per_line({:|>, _, _} = pipe) do
    if Quokka.Config.one_pipe_per_line?() and same_line_nested_pipe?(pipe) do
      break_pipe_chain(pipe)
    else
      pipe
    end
  end

  defp maybe_break_one_pipe_per_line(node), do: node

  defp same_line_nested_pipe?({:|>, meta, [{:|>, inner_meta, _} = inner | _]}) do
    meta[:line] == inner_meta[:line] or same_line_nested_pipe?(inner)
  end

  defp same_line_nested_pipe?(_), do: false

  defp break_pipe_chain(pipe) do
    {start, steps} = unfold_pipe_chain(pipe)
    start_line = Style.max_line(start)

    {pipe, _} =
      Enum.reduce(steps, {start, start_line}, fn {meta, rhs}, {acc, prev_line} ->
        line = prev_line + 1
        pipe_meta = meta |> Keyword.put(:line, line) |> Keyword.put(:newlines, 1)
        acc = {:|>, pipe_meta, [acc, Style.set_line(rhs, line)]}
        {acc, line}
      end)

    pipe
  end

  defp unfold_pipe_chain({:|>, meta, [lhs, rhs]}), do: unfold_pipe_chain(lhs, [{meta, rhs}])
  defp unfold_pipe_chain(start, acc), do: {start, Enum.reverse(acc)}

  defp valid_pipe_start?({op, _, _}) when op in @special_ops, do: true
  # 0-arity Module.function_call()
  defp valid_pipe_start?({{:., _, _}, _, []}), do: true
  # Exempt ecto's `from`
  defp valid_pipe_start?({{:., _, [{_, _, [:Query]}, :from]}, _, _}), do: true
  defp valid_pipe_start?({{:., _, [{_, _, [:Ecto, :Query]}, :from]}, _, _}), do: true
  # map[:foo]
  defp valid_pipe_start?({{:., _, [Access, :get]}, _, _}), do: true
  # 'char#{list} interpolation'
  defp valid_pipe_start?({{:., _, [List, :to_charlist]}, _, _}), do: true
  # n-arity Module.function_call(...args)
  defp valid_pipe_start?({{:., _, [{_, _, mod_list}, fun]}, _, arguments}) when is_list(mod_list) do
    not Quokka.Config.refactor_pipe_chain_starts?() or
      first_arg_excluded_type?(arguments) or
      (Enum.all?(mod_list, &is_atom/1) and
         "#{Enum.join(mod_list, ".")}.#{fun}" in Quokka.Config.pipe_chain_start_excluded_functions())
  end

  # variable
  defp valid_pipe_start?({variable, _, nil}) when is_atom(variable), do: true
  # 0-arity function_call()
  defp valid_pipe_start?({fun, _, []}) when is_atom(fun), do: true

  defp valid_pipe_start?({fun, _, _args}) when fun in [:case, :cond, :if, :quote, :unless, :with, :for] do
    not Quokka.Config.block_pipe_flag?() or fun in Quokka.Config.block_pipe_exclude()
  end

  # function_call(with, args) or sigils. sigils are allowed, function w/ args is not
  defp valid_pipe_start?({fun, meta, args}) when is_atom(fun) do
    not Quokka.Config.refactor_pipe_chain_starts?() or first_arg_excluded_type?(args) or
      (custom_macro?(meta) and
         (not Quokka.Config.block_pipe_flag?() or fun in Quokka.Config.block_pipe_exclude())) or
      "#{fun}" in Quokka.Config.pipe_chain_start_excluded_functions() or
      String.match?("#{fun}", ~r/^sigil_[a-zA-Z]$/)
  end

  defp valid_pipe_start?(_), do: true

  defp custom_macro?(meta), do: Keyword.has_key?(meta, :do)

  defp first_arg_excluded_type?([{:%{}, _, _} | _]),
    do: :map in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{:{}, _, _} | _]),
    do: :tuple in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{:sigil_r, _, _} | _]),
    do: :regex in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{:sigil_R, _, _} | _]),
    do: :regex in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{:<<>>, _, _} | _]),
    do: :bitstring in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{:&, _, _} | _]), do: :fn in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{:fn, _, _} | _]), do: :fn in Quokka.Config.pipe_chain_start_excluded_argument_types()

  defp first_arg_excluded_type?([{_, _, [arg1 | _]} | _]) do
    case arg1 do
      [{{:__block__, [format: :keyword, line: _], _}, _} | _] ->
        :keyword in Quokka.Config.pipe_chain_start_excluded_argument_types() or
          :list in Quokka.Config.pipe_chain_start_excluded_argument_types()

      _ ->
        get_type(arg1) in Quokka.Config.pipe_chain_start_excluded_argument_types()
    end
  end

  defp first_arg_excluded_type?([[{{:__block__, [format: :keyword, line: _], _}, _} | _] | _]),
    do:
      :keyword in Quokka.Config.pipe_chain_start_excluded_argument_types() or
        :list in Quokka.Config.pipe_chain_start_excluded_argument_types()

  # Bare variables are not excluded
  defp first_arg_excluded_type?(_), do: false

  defp get_type(variable) do
    cond do
      is_boolean(variable) -> :boolean
      is_atom(variable) -> :atom
      is_binary(variable) -> :binary
      is_list(variable) -> :list
      is_map(variable) -> :map
      is_number(variable) -> :number
      true -> :unknown
    end
  end
end
