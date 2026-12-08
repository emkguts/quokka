# Copyright 2024 Adobe. All rights reserved.
# Copyright 2025 SmartRent. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

defmodule Quokka.Style.ModuleDirectives do
  @moduledoc """
  Styles up module directives!

  This Style will expand multi-aliases/requires/imports/use and sort the directive within its groups (except `use`s, which cannot be sorted)
  It also adds a blank line after each directive group.

  ## Credo rules

  Rewrites for the following Credo rules:

    * `Credo.Check.Consistency.MultiAliasImportRequireUse` (force expansion)
    * `Credo.Check.Readability.AliasOrder` (we sort `__MODULE__`, which credo doesn't)
    * `Credo.Check.Readability.MultiAlias`
    * `Credo.Check.Readability.StrictModuleLayout` (see section below for details)
    * `Credo.Check.Readability.UnnecessaryAliasExpansion`
    * `Credo.Check.Design.AliasUsage`

  ### Strict Layout

  Modules directives are sorted into the following order:

    * `@shortdoc`
    * `@moduledoc`
    * `@behaviour`
    * `use`
    * `import`
    * `alias`
    * `require`
    * everything else (unchanged)
  """
  @behaviour Quokka.Style

  alias Quokka.AliasEnv
  alias Quokka.Style
  alias Quokka.Zipper

  require Logger

  @directives [:alias, :import, :require, :use]
  @attr_directives [:moduledoc, :shortdoc, :behaviour]
  @defstruct [:schema, :embedded_schema, :defstruct]

  @module_placeholder "Xk9pLm3Qw7_RAND_PLACEHOLDER"
  @moduledoc_false {:@, [line: nil],
                    [
                      {:moduledoc, [line: nil], [{:__block__, [line: nil], [@module_placeholder]}]}
                    ]}

  def run({{:defimpl, _, _children}, _} = zipper, ctx) do
    run_impl_body(zipper, ctx)
  end

  def run({{:defprotocol, _, _children}, _} = zipper, ctx) do
    run_impl_body(zipper, ctx, :defprotocol)
  end

  def run({{:defmodule, _, children}, _} = zipper, ctx) do
    if has_skip_comment?(ctx) do
      {:skip, zipper, ctx}
    else
      [name, [{{:__block__, do_meta, [:do]}, _body}]] = children

      if do_meta[:format] == :keyword do
        {:skip, zipper, ctx}
      else
        moduledoc = moduledoc(name)
        # Move the zipper's focus to the module's body
        body_zipper =
          zipper
          |> Zipper.down()
          |> Zipper.right()
          |> Zipper.down()
          |> Zipper.down()
          |> Zipper.right()

        case Zipper.node(body_zipper) do
          # an empty body - Leave it alone
          {:__block__, _, []} ->
            {:skip, body_zipper, ctx}

          # we want only-child literal block to be handled in the only-child catch-all. it means someone did a weird
          # (that would be a literal, so best case someone wrote a string and forgot to put `@moduledoc` before it)
          {:__block__, _, [_, _ | _]} ->
            {:skip, organize_directives(body_zipper, moduledoc, ctx), ctx}

          # a module whose only child is a moduledoc. nothing to do here!
          # seems weird at first blush but lots of projects/libraries do this with their root namespace module
          {:@, _, [{:moduledoc, _, _}]} ->
            {:skip, zipper, ctx}

          # There's only one child, and it's not a moduledoc. Conditionally add a moduledoc, then style the only_child
          only_child ->
            if moduledoc do
              zipper =
                body_zipper
                |> Zipper.replace({:__block__, [], [moduledoc, only_child]})
                |> organize_directives(nil, ctx)

              {:skip, zipper, ctx}
            else
              run(body_zipper, ctx)
            end
        end
      end
    end
  end

  # Style directives inside of snippets or function defs.
  def run({{directive, _, children}, _} = zipper, ctx) when directive in @directives and is_list(children) do
    # Need to be careful that we aren't getting false positives on variables or fns like `def import(foo)` or `alias = 1`
    case Style.ensure_block_parent(zipper) do
      {:ok, zipper} -> {:skip, zipper |> Zipper.up() |> organize_directives(nil, ctx), ctx}
      # not actually a directive! carry on.
      :error -> {:cont, zipper, ctx}
    end
  end

  # puts `@derive` before `defstruct` etc, fixing compiler warnings
  def run({{:@, _, [{:derive, _, _}]}, _} = zipper, ctx) do
    case Style.ensure_block_parent(zipper) do
      {:ok, {derive, %{l: left_siblings} = z_meta}} ->
        previous_defstruct =
          left_siblings
          |> Stream.with_index()
          |> Enum.find_value(fn
            {{struct_def, meta, _}, index} when struct_def in @defstruct -> {meta[:line], index}
            _ -> nil
          end)

        if previous_defstruct do
          {defstruct_line, defstruct_index} = previous_defstruct
          derive = Style.set_line(derive, defstruct_line - 1)
          left_siblings = List.insert_at(left_siblings, defstruct_index + 1, derive)
          {:skip, Zipper.remove({derive, %{z_meta | l: left_siblings}}), ctx}
        else
          {:cont, zipper, ctx}
        end

      :error ->
        {:cont, zipper, ctx}
    end
  end

  def run(zipper, ctx), do: {:cont, zipper, ctx}

  defp run_impl_body(zipper, ctx, kind \\ :defimpl) do
    if has_skip_comment?(ctx) do
      {:skip, zipper, ctx}
    else
      case impl_body_zipper(zipper, kind) do
        nil ->
          {:skip, zipper, ctx}

        body_zipper ->
          case Zipper.node(body_zipper) do
            {:__block__, _, []} ->
              {:skip, body_zipper, ctx}

            {:__block__, _, [_, _ | _]} ->
              {:skip, organize_directives(body_zipper, nil, ctx), ctx}

            _ ->
              {:skip, zipper, ctx}
          end
      end
    end
  end

  defp impl_body_zipper(zipper, :defimpl) do
    zipper
    |> Zipper.down()
    |> Zipper.rightmost()
    |> Zipper.down()
    |> Zipper.down()
    |> Zipper.right()
  end

  defp impl_body_zipper(zipper, :defprotocol) do
    zipper
    |> Zipper.down()
    |> Zipper.right()
    |> Zipper.down()
    |> Zipper.down()
    |> Zipper.right()
  end

  def moduledoc_placeholder(), do: @module_placeholder

  defp moduledoc({:__aliases__, m, aliases}) do
    name = aliases |> List.last() |> to_string()
    # module names ending with these suffixes will not have a default moduledoc appended
    if !String.ends_with?(
         name,
         ["Test", "Mixfile", "MixProject", "Controller", "Endpoint", "Repo", "Router", "Socket", "View", "HTML", "JSON"]
       ) do
      Style.set_line(@moduledoc_false, m[:line] + 1)
    end
  end

  # a dynamic module name, like `defmodule my_variable do ... end`
  defp moduledoc(_), do: nil

  @acc %{
    shortdoc: [],
    moduledoc: [],
    behaviour: [],
    use: [],
    import: [],
    alias: [],
    require: [],
    nondirectives: [],
    dealiases: %{},
    # attribute name => its value, with aliases resolved
    attrs: %{},
    attr_lifts: [],
    # where the directives live, rather than what's in them; see `init_ctx/1`
    ctx: nil
  }

  defp lift_module_attrs({node, _, _} = ast, %{attrs: attrs} = acc) do
    if map_size(attrs) == 0 do
      {ast, acc}
    else
      # `use` receives its args as AST, and the variable is assigned outside any quote, so both need unquoting
      unquote? = node == :use or acc.ctx.in_quote?
      # `import`, `alias` and `require` options must be literals, so a variable doesn't compile there
      lift? = unquote? or node == :@

      Macro.prewalk(ast, acc, fn
        {:@, m, [{attr, _, _} = var]} = ast, acc ->
          acc = if Map.has_key?(attrs, attr), do: put_scope(acc), else: acc

          cond do
            not Map.has_key?(attrs, attr) ->
              {ast, acc}

            lift? and (attr in acc.attr_lifts or liftable_attr?(attr, attrs[attr], acc.ctx)) ->
              replacement =
                if unquote?,
                  do: {:unquote, [closing: [line: m[:line]], line: m[:line]], [var]},
                  else: var

              {replacement, %{acc | attr_lifts: [attr | acc.attr_lifts]}}

            # sorting would move the directive above the attribute it reads
            true ->
              {ast, block_lift(acc)}
          end

        ast, acc ->
          {ast, acc}
      end)
    end
  end

  defp block_lift(acc), do: put_in(acc.ctx.lift_blocked?, true)

  defp organize_directives(parent, moduledoc, ctx) do
    skip_sorting? =
      has_skip_directive_sorting_comment?(parent, ctx) or has_ignored_module_attribute?(parent)

    if skip_sorting? do
      organize_directives_preserve_order(parent, moduledoc)
    else
      organize_directives_with_sorting(parent, moduledoc)
    end
  end

  # Respect the Credo `StrictModuleLayout` options `ignore_module_attributes` and
  # `ignore: [:module_attribute]`. When a module contains an attribute flagged as
  # ignored, reordering it can break semantics (e.g. hoisting `@moduledoc` above
  # an `@foo` that the moduledoc interpolates), so we fall back to preserve-order
  # mode for the whole module.
  defp has_ignored_module_attribute?(parent) do
    ignore_all? = :module_attribute in Quokka.Config.strict_module_layout_ignore()
    ignored = Quokka.Config.strict_module_layout_ignored_module_attributes()

    parent
    |> Zipper.children()
    |> Enum.any?(fn
      {:@, _, [{attr, _, _}]} when attr not in @attr_directives ->
        ignore_all? or attr in ignored

      _ ->
        false
    end)
  end

  defp organize_directives_preserve_order(parent, moduledoc) do
    # Use zipper to traverse and expand in place, preserving structure
    parent =
      parent
      |> Zipper.traverse(fn
        {{:@, _, [{:moduledoc, _, _}]}, _} = zipper ->
          zipper

        {{directive, _, _}, _} = zipper when directive in @directives ->
          if Quokka.Config.rewrite_multi_alias?() do
            # Expand multi-aliases in place
            node = Zipper.node(zipper)
            expanded = expand(node)

            case expanded do
              [single] ->
                Zipper.replace(zipper, single)

              [first | rest] ->
                # Replace current node with first, then insert siblings after it
                zipper
                |> Zipper.replace(first)
                |> Zipper.insert_siblings(rest)

              [] ->
                Zipper.remove(zipper)
            end
          else
            zipper
          end

        zipper ->
          zipper
      end)

    # Apply alias lifting if enabled
    parent =
      if Quokka.Config.lift_alias?() do
        children = Zipper.children(parent)

        # Build dealias map from existing aliases
        existing_aliases = Enum.filter(children, &match?({:alias, _, _}, &1))
        dealiases = AliasEnv.define(existing_aliases)

        # Find liftable aliases from non-alias content
        non_alias_content = Enum.reject(children, &match?({:alias, _, _}, &1))

        # In preserve-order mode we keep the existing aliases in place, so drop
        # any "liftable" that would just duplicate an alias already present.
        existing_alias_paths =
          existing_aliases
          |> Enum.flat_map(fn
            {:alias, _, [{:__aliases__, _, path}]} -> [path]
            _ -> []
          end)
          |> MapSet.new()

        liftable =
          non_alias_content
          |> find_liftable_aliases(dealiases)
          |> Enum.reject(&MapSet.member?(existing_alias_paths, &1))

        if Enum.any?(liftable) do
          # Create new alias nodes
          m = [line: 999_999]

          new_aliases =
            Enum.map(liftable, fn aliases ->
              AliasEnv.expand(dealiases, {:alias, m, [{:__aliases__, [{:last, m} | m], aliases}]})
            end)

          # Transform children to use lifted aliases
          transformed_children =
            children
            |> Enum.map(fn child ->
              case child do
                {:alias, _, _} -> child
                other -> do_lift_aliases([other], liftable) |> List.first()
              end
            end)

          # Find insertion point: after last alias, or at end of directives
          {insertion_index, line_hint, after_alias?} =
            transformed_children
            |> Enum.with_index()
            |> Enum.reverse()
            |> Enum.reduce_while({nil, nil, false}, fn
              {{:alias, meta, _}, idx}, _acc ->
                {:halt, {idx + 1, meta[:line], true}}

              {{dir, meta, _}, idx}, {nil, nil, false} when dir in @directives or dir == :@ ->
                {:cont, {idx + 1, meta[:line], false}}

              _, acc ->
                {:cont, acc}
            end)

          # Insert lifted aliases at the found position
          {before_insertion, after_insertion} =
            if insertion_index do
              Enum.split(transformed_children, insertion_index)
            else
              {transformed_children, []}
            end

          # If inserting after an alias, remove end_of_expression from the preceding alias
          before_insertion =
            if after_alias? and not Enum.empty?(before_insertion) do
              {dir, meta, args} = List.last(before_insertion)
              most = Enum.drop(before_insertion, -1)
              most ++ [{dir, Keyword.delete(meta, :end_of_expression), args}]
            else
              before_insertion
            end

          # Adjust line numbers and blank lines for new aliases
          new_aliases =
            if line_hint do
              new_aliases
              |> Enum.map(&Style.set_line(&1, line_hint))
              |> then(fn aliases ->
                # Add blank line after the last lifted alias
                case List.last(aliases) do
                  nil ->
                    aliases

                  {dir, meta, args} ->
                    most = Enum.drop(aliases, -1)
                    most ++ [{dir, Keyword.put(meta, :end_of_expression, newlines: 2), args}]
                end
              end)
            else
              new_aliases
            end

          new_children = before_insertion ++ new_aliases ++ after_insertion

          Zipper.replace_children(parent, new_children)
        else
          parent
        end
      else
        parent
      end

    # Add moduledoc if needed and not present
    if moduledoc do
      children = Zipper.children(parent)
      has_moduledoc = Enum.any?(children, &match?({:@, _, [{:moduledoc, _, _}]}, &1))

      if has_moduledoc do
        parent
      else
        parent
        |> Zipper.down()
        |> Zipper.insert_left(moduledoc)
        |> Zipper.up()
      end
    else
      parent
    end
  end

  defp organize_directives_with_sorting(parent, moduledoc) do
    {before, _after} = Enum.split_while(Quokka.Config.strict_module_layout_order(), &(&1 != :alias))

    acc = collect_directives(parent, before)

    # a directive reads an attribute that can't be lifted, so sorting would break it
    if acc.ctx.lift_blocked? do
      organize_directives_preserve_order(parent, moduledoc)
    else
      organize_collected_directives(parent, moduledoc, acc)
    end
  end

  defp collect_directives(parent, before) do
    parent
    |> Zipper.children()
    |> Enum.reduce(%{@acc | ctx: init_ctx(parent)}, fn
      {:@, _, [{attr_directive, _, _}]} = ast, acc when attr_directive in @attr_directives ->
        # attr_directives might get hoisted above aliases, so need to dealias depending on the layout order
        if Enum.member?(before, attr_directive) do
          {ast, acc} = acc.dealiases |> AliasEnv.expand(ast) |> lift_module_attrs(acc)
          %{acc | attr_directive => [ast | acc[attr_directive]]}
        else
          %{acc | attr_directive => [{:after_alias, ast, acc.dealiases} | acc[attr_directive]]}
        end

      {:@, _, [{attr, _, [value]}]} = ast, acc ->
        # A lift can only carry one value, so an attribute that's set more than once stays put.
        # The lifted assignment lands above any aliases, so it needs their full names.
        value =
          cond do
            Map.has_key?(acc.attrs, attr) -> :redefined
            relative_alias?(value, acc.dealiases) -> :relative_alias
            true -> AliasEnv.expand(acc.dealiases, value)
          end

        # a directive above already read the old value
        acc = if attr in acc.attr_lifts, do: block_lift(acc), else: acc

        %{acc | nondirectives: [ast | acc.nondirectives], attrs: Map.put(acc.attrs, attr, value)}

      {directive, _, _} = ast, acc when directive in @directives ->
        {ast, acc} = lift_module_attrs(ast, acc)

        expanded =
          if Quokka.Config.rewrite_multi_alias?() do
            expand(ast)
          else
            [ast |> drop_shadowed_children() |> sort_multi_children()]
          end

        # Directives hoisted above aliases must be expanded unconditionally; directives placed
        # after aliases are tagged with the alias env at their source position and reconciled
        # once the final alias env is known (e.g. when a later alias shadows or introduces a name).
        before_alias? = Enum.member?(before, directive)

        ast =
          cond do
            directive in [:import, :use, :require] and before_alias? ->
              AliasEnv.expand(acc.dealiases, expanded)

            # A later alias can reference an earlier one (`alias Foo.Bar` then `alias Bar.Baz`
            # means `alias Foo.Bar.Baz`). Sorting reorders aliases, which would move the referenced
            # alias after the line that uses it and silently change the meaning of every dependent alias,
            # so we need to resolve each alias to its full path first and let it sort by that. (#179)
            directive == :alias ->
              Enum.map(expanded, &AliasEnv.dealias_directive(acc.dealiases, &1))

            true ->
              Enum.map(expanded, &{:after_alias, &1, acc.dealiases})
          end

        # `require Foo, as: Bar` sets up an alias too, so directives after it resolve `Bar` to `Foo`.
        dealiases =
          case directive do
            :alias -> AliasEnv.define_resolved(acc.dealiases, ast)
            :require -> AliasEnv.define_require_as(acc.dealiases, expanded)
            _ -> acc.dealiases
          end

        # the reverse accounts for `expand` putting things in reading order, whereas we're accumulating in reverse
        %{acc | directive => Enum.reverse(ast, acc[directive]), dealiases: dealiases}

      ast, acc ->
        %{acc | nondirectives: [ast | acc.nondirectives]}
    end)
  end

  defp organize_collected_directives(parent, moduledoc, acc) do
    aliases = acc.alias |> drop_shadowed_aliases() |> disambiguate_aliases() |> Style.reset_newlines()
    {requires, require_as_env} = drop_overridden_require_as(acc.require, acc.dealiases)

    # Directives placed after the alias block are resolved against what the sorted alias block binds.
    # Requires are sorted too, so one may also land after any `require ..., as:` that keeps its binding.
    alias_env = AliasEnv.define(aliases)
    after_alias_envs = Enum.uniq([alias_env, Map.merge(alias_env, require_as_env)])

    # Reversing once we're done accumulating since `reduce`ing into list accs means you're reversed!
    acc =
      acc
      |> Map.new(fn
        {:moduledoc, []} ->
          {:moduledoc, List.wrap(moduledoc)}

        {:use, uses} ->
          {:use, uses |> resolve_after_aliases(after_alias_envs) |> Enum.reverse() |> Style.reset_newlines()}

        {:alias, _} ->
          {:alias, aliases}

        {:require, _} ->
          {:require, requires |> resolve_after_aliases(after_alias_envs) |> sort(false)}

        {directive, to_sort} when directive in [:behaviour, :import] ->
          {directive, to_sort |> resolve_after_aliases(after_alias_envs) |> sort(false)}

        {:dealiases, d} ->
          {:dealiases, d}

        {k, v} when k in [:moduledoc, :shortdoc] ->
          {k, v |> resolve_after_aliases(after_alias_envs) |> Enum.reverse()}

        {key, value} when key in [:attrs, :ctx] ->
          {key, value}

        {k, v} ->
          {k, Enum.reverse(v)}
      end)
      |> lift_aliases()

    # Not happy with it, but this does the work to move module attribute assignments above the module or quote or whatever
    # Given that it'll only be run once and not again, i'm okay with it being inefficient
    {acc, parent} =
      if Enum.any?(acc.attr_lifts) do
        lifts = acc.attr_lifts
        attrs = acc.attrs
        # the variable is assigned outside the quote, so references inside it must be unquoted
        in_quote? = acc.ctx.in_quote?

        nondirectives =
          Enum.map(acc.nondirectives, fn
            {:@, m, [{attr, am, _}]} = ast ->
              if attr in lifts do
                var = {attr, am, nil}
                value = if in_quote?, do: {:unquote, [closing: [line: m[:line]], line: m[:line]], [var]}, else: var
                {:@, m, [{attr, am, [value]}]}
              else
                ast
              end

            ast ->
              ast
          end)

        assignments =
          Enum.flat_map(acc.nondirectives, fn
            {:@, m, [{attr, am, [_val]}]} ->
              if attr in lifts do
                # `unquote(expr)` is the only quoted value that's liftable, and outside the quote it's just `expr`
                val = with {:unquote, _, [inner]} <- attrs[attr], do: inner
                [{:=, m, [{attr, am, nil}, val]}]
              else
                []
              end

            _ ->
              []
          end)

        {past, _} = parent

        parent =
          parent
          |> Zipper.up()
          |> Style.find_nearest_block()
          |> Zipper.prepend_siblings(assignments)
          |> Zipper.find(&(&1 == past))

        {%{acc | nondirectives: nondirectives}, parent}
      else
        {acc, parent}
      end

    nondirectives = acc.nondirectives

    directives =
      Quokka.Config.strict_module_layout_order()
      |> Enum.map(&Map.get(acc, &1, []))
      |> Stream.concat()
      |> fix_line_numbers(List.first(nondirectives))

    # the # of aliases can be decreased during sorting - if there were any, we need to be sure to write the deletion
    if Enum.empty?(directives) do
      Zipper.replace_children(parent, nondirectives)
    else
      # this ensures we continue the traversal _after_ any directives
      parent
      |> Zipper.replace_children(directives)
      |> Zipper.down()
      |> Zipper.rightmost()
      |> Zipper.insert_siblings(nondirectives)
    end
  end

  # `scope` is filled in by `put_scope/1` the first time an attribute lift is considered
  defp init_ctx(parent) do
    ctx = %{in_quote?: false, lift_attrs?: true, lift_blocked?: false, parent: parent, scope: nil}

    case quote_opts(parent) do
      nil -> ctx
      # lifting relies on `unquote` to get the variable back into the quote
      opts -> if unquote_enabled?(opts), do: %{ctx | in_quote?: true}, else: %{ctx | lift_attrs?: false}
    end
  end

  # `parent` is a `do` block; its ancestors are the `do:` keyword pair, the keyword list, then the call
  defp quote_opts(parent) do
    with {_, _} = pair <- Zipper.up(parent),
         {_, _} = keywords <- Zipper.up(pair),
         {{:quote, _, args}, _} <- Zipper.up(keywords) do
      case args do
        # `quote do ... end`, or `quote opts, do: ...` where the options share the keyword list with `do:`
        [keywords] -> Enum.reject(keywords, &match?({{:__block__, _, [:do]}, _}, &1))
        [opts, _do_block] when is_list(opts) -> opts
        # options we can't read, like `quote opts do`
        _ -> :unknown
      end
    else
      _ -> nil
    end
  end

  # `bind_quoted` disables `unquote` unless `unquote: true` is given. Options we can't read are treated as disabled.
  defp unquote_enabled?(:unknown), do: false

  defp unquote_enabled?(opts) do
    opts = Enum.map(opts, fn {{:__block__, _, [key]}, value} -> {key, value} end)

    case Keyword.fetch(opts, :unquote) do
      {:ok, {:__block__, _, [true]}} -> true
      {:ok, _} -> false
      :error -> not Keyword.has_key?(opts, :bind_quoted)
    end
  end

  # an attribute named `_foo` would become a variable that's read despite its underscore
  defp liftable_attr?(attr, value, ctx) do
    ctx.lift_attrs? and value not in [:redefined, :relative_alias] and not String.starts_with?(to_string(attr), "_") and
      attr not in ctx.scope.vars and liftable_value?(value, ctx)
  end

  # Inside a quote, `unquote(expr)` runs in the macro, which is exactly where the lifted assignment goes.
  # Anything around an `unquote` would move from the caller into the macro.
  defp liftable_value?({:unquote, _, [_]}, %{in_quote?: true}), do: true
  defp liftable_value?(value, ctx), do: literal?(value, ctx.scope.modules)

  # Values that mean the same thing anywhere, and can be `unquote`d into a `use`.
  # Calls, variables, attributes, maps, sigils and `__MODULE__` all depend on where they're evaluated or can't be unquoted.
  defp literal?({:__block__, _, [value]}, modules), do: literal?(value, modules)
  # an alias for a module defined in this file, or under `__MODULE__`, resolves relative to that module
  defp literal?({:__aliases__, _, [first | _]}, modules), do: is_atom(first) and first not in modules
  defp literal?({left, right}, modules), do: literal?(left, modules) and literal?(right, modules)
  defp literal?(list, modules) when is_list(list), do: Enum.all?(list, &literal?(&1, modules))
  defp literal?(value, _), do: is_atom(value) or is_number(value) or is_binary(value)

  # `alias __MODULE__.Child` can't be expanded to a full name, so `Child` only means something inside the module
  defp relative_alias?(value, dealiases) do
    value
    |> Macro.prewalker()
    |> Enum.any?(fn
      {:__aliases__, _, [first | _]} -> not Enum.all?(Map.get(dealiases, first, []), &is_atom/1)
      _ -> false
    end)
  end

  @defs [:def, :defp, :defmacro, :defmacrop]

  defp put_scope(%{ctx: %{scope: nil} = ctx} = acc), do: %{acc | ctx: %{ctx | scope: scope(ctx.parent)}}
  defp put_scope(acc), do: acc

  # Within the enclosing function (or the whole file at the top level), the variable names a lifted assignment
  # could clash with and the modules an alias might resolve relative to
  defp scope(parent) do
    scope =
      parent
      |> Stream.unfold(&if(&1, do: {&1, Zipper.up(&1)}))
      |> Enum.find_value(fn
        {{def, _, _} = node, _} when def in @defs -> node
        {node, nil} -> node
        _ -> nil
      end)

    {_, scope} =
      Macro.prewalk(scope, %{vars: MapSet.new(), modules: MapSet.new()}, fn
        # `@foo` isn't a variable named `foo`
        {:@, _, _}, scope ->
          {nil, scope}

        # nor is `def foo, do: ...`, though its params are
        {def, m, [head | rest]}, scope when def in @defs ->
          {{def, m, [def_params(head) | rest]}, scope}

        {:defmodule, _, [{:__aliases__, _, [first | _]} | _]} = ast, scope ->
          {ast, %{scope | modules: MapSet.put(scope.modules, first)}}

        {name, _, ctx} = ast, scope when is_atom(name) and is_atom(ctx) ->
          {ast, %{scope | vars: MapSet.put(scope.vars, name)}}

        ast, scope ->
          {ast, scope}
      end)

    scope
  end

  defp def_params({:when, _, [head | guards]}), do: [def_params(head) | guards]
  defp def_params({_name, _, params}) when is_list(params), do: params
  defp def_params(_head), do: []

  defp lift_aliases(%{alias: aliases, nondirectives: nondirectives} = acc) do
    # we can't use the dealias map built into state as that's what things look like before sorting
    # now that we've sorted, it could be different!
    dealiases = AliasEnv.define(aliases)

    {_before, [_alias | after_alias]} =
      Quokka.Config.strict_module_layout_order()
      |> Enum.split_while(&(&1 != :alias))

    liftable =
      if Quokka.Config.lift_alias?() do
        Map.take(acc, after_alias)
        |> Map.values()
        |> List.flatten()
        |> Kernel.++(nondirectives)
        |> find_liftable_aliases(dealiases)
      else
        []
      end

    if Enum.any?(liftable) do
      # This is a silly hack that helps comments stay put.
      # The `cap_line` algo was designed to handle high-line stuff moving up into low line territory, so we set our
      # new node to have an arbitrarily high line annnnd comments behave! i think.
      m = [line: 999_999]

      aliases =
        liftable
        |> Enum.map(&AliasEnv.expand(dealiases, {:alias, m, [{:__aliases__, [{:last, m} | m], &1}]}))
        |> Enum.concat(aliases)
        |> disambiguate_aliases()
        |> Style.reset_newlines()

      lifted_directives =
        Map.take(acc, after_alias)
        |> Map.new(fn
          {:behaviour, ast_nodes} -> {:behaviour, ast_nodes}
          {:use, ast_nodes} -> {:use, do_lift_aliases(ast_nodes, liftable)}
          {directive, ast_nodes} -> {directive, ast_nodes |> do_lift_aliases(liftable) |> sort(false)}
        end)

      nondirectives = do_lift_aliases(nondirectives, liftable)

      Map.merge(acc, lifted_directives)
      |> Map.merge(%{nondirectives: nondirectives, alias: aliases})
    else
      acc
    end
  end

  defp find_liftable_aliases(ast, dealiases) do
    # `require Foo, as: Bar` binds `Bar` just like an alias does
    require_as_names = for node <- ast, {:ok, as, _} <- [AliasEnv.require_as(%{}, node)], do: as

    excluded =
      dealiases
      |> Map.keys()
      |> Enum.concat(require_as_names)
      |> Enum.into(Quokka.Config.lift_alias_excluded_lastnames())

    firsts = MapSet.new(dealiases, fn {_last, [first | _]} -> first end)

    ast
    |> Zipper.zip()
    # we're reducing a datastructure that looks like
    # %{last => {aliases, seen_before?} | :some_collision_probelm}
    |> Zipper.reduce_while(%{}, fn
      # we don't want to rewrite alias name `defx Aliases ... do` of these three keywords
      {{defx, _, args}, _} = zipper, lifts when defx in [:defmodule, :defimpl, :defprotocol] ->
        # don't conflict with submodules, which elixir automatically aliases
        # we could've done this earlier when building excludes from aliases, but this gets it done without two traversals.
        lifts =
          case args do
            [{:__aliases__, _, aliases} | _] when defx == :defmodule ->
              Map.put(lifts, List.last(aliases), :collision_with_submodule)

            _ ->
              lifts
          end

        # move the focus to the body block, zkipping over the alias (and the `for` keyword for `defimpl`)
        {:skip, zipper |> Zipper.down() |> Zipper.rightmost() |> Zipper.down() |> Zipper.down(), lifts}

      {{:quote, _, _}, _} = zipper, lifts ->
        {:skip, zipper, lifts}

      {{:__aliases__, _, [:"Elixir" | _]}, _} = zipper, lifts ->
        {:skip, zipper, lifts}

      {{:__aliases__, _, [first, _ | _] = aliases}, _} = zipper, lifts ->
        if Enum.all?(aliases, &is_atom/1) do
          alias_string = Enum.join(aliases, ".")

          included_namespace? =
            case Quokka.Config.lift_alias_only() do
              nil ->
                true

              only ->
                only
                |> List.wrap()
                |> Enum.any?(&Regex.match?(&1, alias_string))
            end

          excluded_namespace? =
            Quokka.Config.lift_alias_excluded_namespaces()
            |> MapSet.filter(fn namespace ->
              String.starts_with?(alias_string, Atom.to_string(namespace) <> ".")
            end)
            |> MapSet.size() > 0

          last = List.last(aliases)

          lifts =
            cond do
              # this alias existed before running format, so let's ensure it gets lifted
              dealiases[last] == aliases ->
                Map.put(lifts, last, {aliases, Quokka.Config.lift_alias_frequency() + 1})

              # this alias would conflict with an existing alias, or the namespace is excluded, or the depth is too shallow
              last in excluded or excluded_namespace? or length(aliases) <= Quokka.Config.lift_alias_depth() ->
                lifts

              # aliasing this would change the meaning of an existing alias
              last > first and last in firsts ->
                lifts

              # if only is set, don't lift aliases that don't match the only regex
              not included_namespace? ->
                lifts

              # Never seen this alias before
              is_nil(lifts[last]) ->
                Map.put(lifts, last, {aliases, 1})

              # We've seen this before, add and do some bookkeeping for first-collisions
              match?({^aliases, n} when is_integer(n), lifts[last]) ->
                Map.put(lifts, last, {aliases, elem(lifts[last], 1) + 1})

              # There is some type of collision
              true ->
                lifts
            end

          {:skip, zipper, Map.put(lifts, first, :collision_with_first)}
        else
          {:skip, zipper, lifts}
        end

      {{directive, _, [{:__aliases__, _, _} | _]}, _} = zipper, lifts when directive in [:use, :import, :behaviour] ->
        {:cont, zipper |> Zipper.down() |> Zipper.rightmost(), lifts}

      zipper, lifts ->
        {:cont, zipper, lifts}
    end)
    |> Enum.filter(fn {_last, value} ->
      case value do
        {_aliases, count} -> count > Quokka.Config.lift_alias_frequency()
        _ -> false
      end
    end)
    |> MapSet.new(fn {_, {aliases, _count}} -> aliases end)
  end

  defp do_lift_aliases(ast, to_alias) do
    ast
    |> Zipper.zip()
    |> Zipper.traverse_while(fn
      {{defx, _, [{:__aliases__, _, _} | _]}, _} = zipper
      when defx in [:defmodule, :defimpl, :defprotocol] ->
        # move the focus to the body block, zkipping over the alias (and the `for` keyword for `defimpl`)
        {:cont,
         zipper
         |> Zipper.down()
         |> Zipper.rightmost()
         |> Zipper.down()
         |> Zipper.down()
         |> Zipper.right()}

      {{:quote, _, _}, _} = zipper ->
        # don't rewrite references inside a quote block: the lifted alias does not
        # exist at the macro's expansion site, so shortening breaks the expansion
        {:skip, zipper}

      {{:alias, _, [{:__aliases__, _, [_, _ | _] = aliases}]}, _} = zipper ->
        # the alias was aliased deeper down. we've lifted that alias to a root, so delete this alias
        if aliases in to_alias and Enum.all?(aliases, &is_atom/1) and
             length(aliases) > Quokka.Config.lift_alias_depth(),
           do: {:cont, Zipper.remove(zipper)},
           else: {:cont, zipper}

      {{:__aliases__, meta, [_, _ | _] = aliases}, _} = zipper ->
        if aliases in to_alias and Enum.all?(aliases, &is_atom/1) and
             length(aliases) > Quokka.Config.lift_alias_depth(),
           do: {:cont, Zipper.replace(zipper, {:__aliases__, meta, [List.last(aliases)]})},
           else: {:cont, zipper}

      zipper ->
        {:cont, zipper}
    end)
    |> Zipper.node()
  end

  # Deletes root level aliases ala (`alias Foo` -> ``)
  defp expand({:alias, _, [{:__aliases__, _, [_]}]}), do: []

  # import Foo.{Bar, Baz}
  # =>
  # import Foo.Bar
  # import Foo.Baz
  defp expand({directive, meta, [{{:., _, [{:__aliases__, _, module}, :{}]}, _, right}]}) do
    expanded =
      Enum.map(right, fn {_, child_meta, segments} ->
        {directive, child_meta, [{:__aliases__, [line: child_meta[:line]], module ++ segments}]}
      end)

    preserve_end_of_expression(expanded, meta)
  end

  # alias __MODULE__.{Bar, Baz}
  defp expand({directive, meta, [{{:., _, [{:__MODULE__, _, _} = module, :{}]}, _, right}]}) do
    expanded =
      Enum.map(right, fn {_, child_meta, segments} ->
        {directive, child_meta, [{:__aliases__, [line: child_meta[:line]], [module | segments]}]}
      end)

    preserve_end_of_expression(expanded, meta)
  end

  defp expand(other), do: [other]

  # Preserves the end_of_expression metadata from the original node on the last expanded node
  defp preserve_end_of_expression(expanded, meta) do
    case expanded do
      [] ->
        []

      [single] ->
        {dir, child_meta, args} = single
        [{dir, Keyword.merge(child_meta, Keyword.take(meta, [:end_of_expression])), args}]

      list ->
        {last_dir, last_meta, last_args} = List.last(list)
        most = Enum.drop(list, -1)
        most ++ [{last_dir, Keyword.merge(last_meta, Keyword.take(meta, [:end_of_expression])), last_args}]
    end
  end

  # When multi directives are not expanded, maintain brace form but sort inner items
  defp sort_multi_children({directive, dm, [{{:., m, [{left_type, _, _} = left, :{}]}, meta, right}]})
       when directive in @directives and left_type in [:__aliases__, :__MODULE__] do
    {directive, dm, [{{:., m, [left, :{}]}, meta, sort_terms(right)}]}
  end

  defp sort_multi_children(other), do: other

  defp resolve_after_aliases(items, final_envs) do
    Enum.map(items, fn
      {:after_alias, ast, env_at_use} -> AliasEnv.reconcile_after_aliases(ast, env_at_use, final_envs)
      ast -> ast
    end)
  end

  # `require Foo, as: Bar` sets up an alias for `Bar`, and sorting moves it below every alias. When a later
  # alias (or require) rebinds `Bar`, the `as:` binding was already dead by the end of the block, but kept
  # below the alias block it would override that later binding. So drop `as:` from those requires.
  # Returns the requires and the bindings of the `require ..., as:` directives that keep theirs.
  defp drop_overridden_require_as(requires, final_dealiases) do
    Enum.map_reduce(requires, %{}, fn
      {:after_alias, ast, env_at_use} = item, require_as_env ->
        case AliasEnv.require_as(env_at_use, ast) do
          {:ok, as, target} ->
            if AliasEnv.same_target?(Map.get(final_dealiases, as), target),
              do: {item, Map.put(require_as_env, as, target)},
              else: {{:after_alias, drop_as_opt(ast), env_at_use}, require_as_env}

          :none ->
            {item, require_as_env}
        end

      ast, require_as_env ->
        {ast, require_as_env}
    end)
  end

  defp drop_as_opt({:require, meta, [target, opts]}) do
    case Enum.reject(opts, &(match?({{:__block__, _, [:as]}, _}, &1) or match?({:as, _}, &1))) do
      [] -> {:require, meta, [target]}
      opts -> {:require, meta, [target, opts]}
    end
  end

  # Within one `alias Foo.{...}`, a later child that binds the same name wins: `alias C.{B.A, A}` leaves
  # `A` as `C.A`. Sorting the children would reverse that, so drop the earlier child first.
  defp drop_shadowed_children({:alias, meta, [{{:., dm, [left, :{}]}, cm, children}]} = ast) do
    {kept, _names} =
      children
      |> Enum.reverse()
      |> Enum.reduce({[], MapSet.new()}, fn
        {:__aliases__, _, segs} = child, {kept, names} ->
          case List.last(segs) do
            name when is_atom(name) ->
              if MapSet.member?(names, name),
                do: {kept, names},
                else: {[child | kept], MapSet.put(names, name)}

            _ ->
              {[child | kept], names}
          end

        child, {kept, names} ->
          {[child | kept], names}
      end)

    case kept do
      ^children ->
        ast

      # Like `prune_shadowed_alias/2`, collapse a brace that pruning leaves with a single child
      [{:__aliases__, child_meta, segs}] when elem(left, 0) in [:__aliases__, :__MODULE__] ->
        collapse_multi_alias(left, segs, meta, child_meta)

      _ ->
        {:alias, meta, [{{:., dm, [left, :{}]}, cm, kept}]}
    end
  end

  defp drop_shadowed_children(ast), do: ast

  # When two aliases bind the same short name (e.g. `alias D.D` followed by `alias A.D`,
  # or `alias A.B` followed by `alias B.B`), Elixir's last-write-wins semantics mean only
  # the later alias remains in effect after the directive block (all earlier dependent
  # directives and aliases have already been expanded in source order). Dropping shadowed
  # earlier aliases prevents sorting from reversing which binding wins.
  #
  # `reversed_aliases` is already in reverse source order (latest alias first).
  defp drop_shadowed_aliases(reversed_aliases) do
    {kept, _seen} =
      Enum.reduce(reversed_aliases, {[], %{}}, fn ast, {kept, seen} ->
        case prune_shadowed_alias(ast, seen) do
          {:drop, seen} -> {kept, seen}
          {:keep, pruned, seen} -> {[pruned | kept], seen}
        end
      end)

    kept
  end

  defp prune_shadowed_alias({:alias, _, [{:__aliases__, _, modules} | opts]} = ast, seen) do
    bound =
      case AliasEnv.alias_as_opt(opts) do
        {:ok, as} ->
          {:ok, as}

        :dynamic ->
          :dynamic

        :none ->
          case List.last(modules) do
            as when is_atom(as) -> {:ok, as}
            _ -> :dynamic
          end
      end

    case bound do
      {:ok, name} ->
        target = canonical_target(modules)

        if shadowed?(seen, name, target),
          do: {:drop, seen},
          else: {:keep, ast, Map.put_new(seen, name, target)}

      :dynamic ->
        {:keep, ast, seen}
    end
  end

  defp prune_shadowed_alias({:alias, _, [{:__MODULE__, _, _} | opts]} = ast, seen) do
    case AliasEnv.alias_as_opt(opts) do
      {:ok, name} ->
        if shadowed?(seen, name, [:__MODULE__]),
          do: {:drop, seen},
          else: {:keep, ast, Map.put_new(seen, name, [:__MODULE__])}

      _ ->
        {:keep, ast, seen}
    end
  end

  defp prune_shadowed_alias({:alias, meta, [{{:., dm, [left, :{}]}, cm, children}]} = ast, seen) do
    prefix = multi_prefix(left)

    remaining =
      Enum.reject(children, fn
        {:__aliases__, _, segs} ->
          last = List.last(segs)
          target = if prefix, do: prefix ++ segs, else: :dynamic
          is_atom(last) and shadowed?(seen, last, target)

        _ ->
          false
      end)

    new_seen =
      Enum.reduce(remaining, seen, fn
        {:__aliases__, _, segs}, acc ->
          case List.last(segs) do
            last when is_atom(last) ->
              target = if prefix, do: prefix ++ segs, else: :dynamic
              Map.put_new(acc, last, target)

            _ ->
              acc
          end

        _, acc ->
          acc
      end)

    case remaining do
      [] ->
        {:drop, new_seen}

      ^children ->
        {:keep, ast, new_seen}

      [{:__aliases__, child_meta, segs}] ->
        single = collapse_multi_alias(left, segs, meta, child_meta)
        {:keep, single, new_seen}

      _ ->
        {:keep, {:alias, meta, [{{:., dm, [left, :{}]}, cm, remaining}]}, new_seen}
    end
  end

  defp prune_shadowed_alias(ast, seen), do: {:keep, ast, seen}

  defp shadowed?(_seen, _name, :dynamic), do: false

  defp shadowed?(seen, name, target) do
    case Map.fetch(seen, name) do
      {:ok, :dynamic} -> false
      {:ok, existing} -> existing != target
      :error -> false
    end
  end

  defp canonical_target([:"Elixir" | rest]) when rest != [], do: canonical_target(rest)
  defp canonical_target([{:__MODULE__, _, _} | rest]), do: [:__MODULE__ | rest]
  defp canonical_target(modules), do: modules

  defp multi_prefix({:__aliases__, _, ns}), do: canonical_target(ns)
  defp multi_prefix({:__MODULE__, _, _}), do: [:__MODULE__]
  defp multi_prefix(_), do: nil

  defp collapse_multi_alias({:__aliases__, _, ns}, segs, meta, child_meta) do
    {:alias, meta, [{:__aliases__, [line: child_meta[:line]], ns ++ segs}]}
  end

  defp collapse_multi_alias({:__MODULE__, _, _} = mod, segs, meta, child_meta) do
    {:alias, meta, [{:__aliases__, [line: child_meta[:line]], [mod | segs]}]}
  end

  # By the time we get here each alias has already been expanded to its full path against the aliases that
  # preceded it in source order (e.g. `alias Foo.Bar` then `alias Bar.Baz` becomes `alias Foo.Bar.Baz`).
  # However, sorting can still reorder an alias ahead of another alias it depends on, silently changing its meaning:
  # a top-level `B.E` written before `alias A.B` would resolve to `A.B.E` once sorted below it (#179).
  # So we sort first, then resolve each alias against only the aliases sorted *ahead* of it; a path whose
  # meaning would change at its final position gets `Elixir.`-prefixed, while paths that still sort ahead
  # of the alias that shadows their first segment are left untouched. Prefixing changes an alias's sort key,
  # so we re-sort and repeat until nothing new needs disambiguating (each pass permanently prefixes at
  # least one alias, so this is guaranteed to terminate).
  defp disambiguate_aliases(aliases) do
    sorted = sort_terms(aliases)

    {disambiguated, _env} =
      Enum.map_reduce(sorted, %{}, fn ast, env ->
        ast = AliasEnv.dealias_directive(env, ast, disambiguate: true)
        {ast, AliasEnv.define_resolved(env, ast)}
      end)

    if disambiguated == sorted do
      sorted
    else
      disambiguate_aliases(disambiguated)
    end
  end

  defp sort(directives, skip_sorting?) do
    directives
    |> then(fn dirs ->
      if skip_sorting? do
        # When skipping sorting, we still need to reverse since we accumulated in reverse order
        Enum.reverse(dirs)
      else
        sort_terms(dirs)
      end
    end)
    |> Style.reset_newlines()
  end

  defp sort_terms(asts) do
    sort_method = Quokka.Config.sort_order()

    asts
    |> Enum.map(fn ast ->
      key = get_sort_key(ast, sort_method)
      tie = Macro.to_string(ast)
      tie = if sort_method == :ascii, do: tie, else: String.downcase(tie)
      {ast, key, tie}
    end)
    |> Enum.uniq_by(fn {_, key, tie} -> {key, tie} end)
    |> Enum.sort_by(fn {_, key, tie} -> {key, tie} end)
    |> Enum.map(&elem(&1, 0))
  end

  # Get the sort key for an alias, using first child's full path for multi-aliases
  # This ensures compatibility with Credo.Check.Readability.AliasOrder which compares
  # the first expanded child module path, not just the parent module.
  defp get_sort_key({:alias, _, [{{:., _, [{:__aliases__, _, mod_list}, :{}]}, _, children}]}, sort_method) do
    # Multi-alias: use alias parent.first_alphabetical_child as sort key
    parent = Enum.map_join(mod_list, ".", &segment_to_string/1)

    # Sort children to get the alphabetically first one
    first_child =
      children
      |> Enum.map(fn {:__aliases__, _, parts} ->
        {Enum.map_join(parts, ".", &segment_to_string/1), parts}
      end)
      |> Enum.sort_by(fn {str, _} ->
        if sort_method == :ascii, do: str, else: String.downcase(str)
      end)
      |> List.first()
      |> elem(1)
      |> Enum.map_join(".", &segment_to_string/1)

    full_path = "alias #{parent}.#{first_child}"
    if sort_method == :ascii, do: full_path, else: String.downcase(full_path)
  end

  defp get_sort_key({:alias, _, [{{:., _, [{:__MODULE__, _, _}, :{}]}, _, children}]}, sort_method) do
    # Multi-alias with __MODULE__: use alias __MODULE__.first_alphabetical_child as sort key

    # Sort children to get the alphabetically first one
    first_child =
      children
      |> Enum.map(fn {:__aliases__, _, parts} ->
        {Enum.map_join(parts, ".", &segment_to_string/1), parts}
      end)
      |> Enum.sort_by(fn {str, _} ->
        if sort_method == :ascii, do: str, else: String.downcase(str)
      end)
      |> List.first()
      |> elem(1)
      |> Enum.map_join(".", &segment_to_string/1)

    full_path = "alias __MODULE__.#{first_child}"
    if sort_method == :ascii, do: full_path, else: String.downcase(full_path)
  end

  defp get_sort_key(directive, sort_method) do
    # Single alias or other directive: use macro string representation
    str = Macro.to_string(directive)
    if sort_method == :ascii, do: str, else: String.downcase(str)
  end

  # `alias __MODULE__.Foo.{A, B}` has a `__MODULE__` node among its segments
  defp segment_to_string(segment) when is_atom(segment), do: Atom.to_string(segment)
  defp segment_to_string(segment), do: Macro.to_string(segment)

  defp has_skip_comment?(context) do
    skip_module_directives = Enum.any?(context.comments, &String.contains?(&1.text, "quokka:skip-module-directives"))
    skip_module_reordering = Enum.any?(context.comments, &String.contains?(&1.text, "quokka:skip-module-reordering"))

    if skip_module_reordering do
      Logger.warning("skip-module-reordering is deprecated in favor of skip-module-directives")
    end

    skip_module_directives or skip_module_reordering
  end

  defp has_skip_directive_sorting_comment?(parent, context) do
    case directive_block_span(parent) do
      {nil, _} ->
        false

      {start_line, end_line} ->
        Enum.any?(context.comments, fn comment ->
          String.contains?(comment.text, "quokka:skip-module-directive-reordering") and
            comment.line >= start_line and comment.line <= end_line
        end)
    end
  end

  defp directive_block_span(parent) do
    child_lines =
      parent
      |> Zipper.children()
      |> Enum.map(&node_line/1)
      |> Enum.reject(&is_nil/1)

    case child_lines do
      [] ->
        case Style.meta(Zipper.node(parent)) do
          %{line: line} when not is_nil(line) -> {line, line}
          _ -> {nil, nil}
        end

      lines ->
        {Enum.min(lines) - 1, Enum.max(lines)}
    end
  end

  defp node_line({_, meta, _}), do: meta[:line]
  defp node_line(_), do: nil

  # TODO investigate removing this in favor of the Style.post_sort_cleanup(node, comments)
  # "Fixes" the line numbers of nodes who have had their orders changed via sorting or other methods.
  # This "fix" simply ensures that comments don't get wrecked as part of us moving AST nodes willy-nilly.
  #
  # The fix is rather naive, and simply enforces the following property on the code:
  # A given node must have a line number less than the following node.
  # Et voila! Comments behave much better.
  #
  # ## In Detail
  #
  # For example, given document
  #
  #   1: defmodule ...
  #   2: alias B
  #   3: # this is foo
  #   4: def foo ...
  #   5: alias A
  #
  # Sorting aliases the ast node for  would put `alias A` (line 5) before `alias B` (line 2).
  #
  #   1: defmodule ...
  #   5: alias A
  #   2: alias B
  #   3: # this is foo
  #   4: def foo ...
  #
  # Elixir's document algebra would then encounter `line: 5` and immediately dump all comments with `line <= 5`,
  # meaning after running through the formatter we'd end up with
  #
  #   1: defmodule
  #   2: # hi
  #   3: # this is foo
  #   4: alias A
  #   5: alias B
  #   6:
  #   7: def foo ...
  #
  # This function fixes that by seeing that `alias A` has a higher line number than its following sibling `alias B` and so
  # updates `alias A`'s line to be preceding `alias B`'s line.
  #
  # Running the results of this function through the formatter now no longer dumps the comments prematurely
  #
  #   1: defmodule ...
  #   2: alias A
  #   3: alias B
  #   4: # this is foo
  #   5: def foo ...
  defp fix_line_numbers(nodes, nil), do: fix_line_numbers(nodes, 999_999)
  defp fix_line_numbers(nodes, {_, meta, _}), do: fix_line_numbers(nodes, meta[:line])
  defp fix_line_numbers(nodes, max), do: nodes |> Enum.reverse() |> do_fix_lines(max, [])

  defp do_fix_lines([], _, acc), do: acc

  defp do_fix_lines([{_, meta, _} = node | nodes], max, acc) do
    line = meta[:line]

    # the -2 is just an ugly hack to leave room for one-liner comments and not hijack them.
    if line > max,
      do: do_fix_lines(nodes, max, [Style.shift_line(node, max - line - 2) | acc]),
      else: do_fix_lines(nodes, line, [node | acc])
  end
end
