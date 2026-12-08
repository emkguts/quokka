defmodule Quokka.AliasEnv do
  @moduledoc """
  A datastructure for maintaining something like compiler alias state when traversing AST.

  Not anywhere as correct as what the compiler gives us, but close enough for open source work.

  A alias env is a map from an alias's `as` to its resolution in a context.

  Given the ast for

      alias Foo.Bar

  we'd create the env:

      %{:Bar => [:Foo, :Bar]}
  """
  def define(env \\ %{}, ast)

  def define(env, asts) when is_list(asts), do: Enum.reduce(asts, env, &define(&2, &1))

  def define(env, {:alias, _, [{{:., _, [{:__aliases__, _, ns}, :{}]}, _, children}]}) do
    base =
      case ns do
        [:"Elixir" | canonical] when canonical != [] -> canonical
        _ -> do_expand(env, ns)
      end

    put_multi(env, base, children)
  end

  def define(env, {:alias, _, [{{:., _, [{:__MODULE__, _, _}, :{}]}, _, _}]} = ast),
    do: define_module_relative(env, ast)

  def define(env, {:alias, _, [{:__MODULE__, _, _} | _]} = ast), do: define_module_relative(env, ast)

  def define(env, {:alias, _, [{:__aliases__, _, aliases} | opts]}) do
    case bound_as(aliases, opts) do
      {:ok, as} -> define(env, aliases, as)
      :dynamic -> env
    end
  end

  def define(env, _ast), do: env

  @doc """
  Records alias bindings whose paths have already been resolved against `env`, without expanding
  their leading segments a second time.
  """
  def define_resolved(env, asts) when is_list(asts), do: Enum.reduce(asts, env, &define_resolved(&2, &1))

  def define_resolved(env, {:alias, _, [{{:., _, [{:__aliases__, _, ns}, :{}]}, _, children}]}) do
    base =
      case ns do
        [:"Elixir" | canonical] when canonical != [] -> canonical
        _ -> ns
      end

    put_multi(env, base, children)
  end

  def define_resolved(env, {:alias, _, [{{:., _, [{:__MODULE__, _, _}, :{}]}, _, _}]} = ast),
    do: define_module_relative(env, ast)

  def define_resolved(env, {:alias, _, [{:__MODULE__, _, _} | _]} = ast), do: define_module_relative(env, ast)

  def define_resolved(env, {:alias, _, [{:__aliases__, _, modules} | opts]}) do
    case bound_as(modules, opts) do
      {:ok, as} -> put_resolved(env, modules, as)
      :dynamic -> env
    end
  end

  def define_resolved(env, _ast), do: env

  # `alias __MODULE__.{Foo, Bar}` and `alias __MODULE__, as: Mod` bind names to paths under the current
  # module. Nothing can expand `__MODULE__` itself, so these are recorded as written.
  defp define_module_relative(env, {:alias, _, [{{:., _, [{:__MODULE__, _, _} = mod, :{}]}, _, children}]}) do
    put_multi(env, [mod], children)
  end

  defp define_module_relative(env, {:alias, _, [{:__MODULE__, _, _} = mod | opts]}) do
    case alias_as_opt(opts) do
      {:ok, as} -> Map.put(env, as, [mod])
      _ -> env
    end
  end

  @doc """
  Whether two resolved paths name the same module. `__MODULE__` nodes carry line metadata, which is ignored.
  """
  def same_target?(a, b), do: comparable(a) == comparable(b)

  defp comparable([{:__MODULE__, _, ctx} | rest]), do: [{:__MODULE__, [], ctx} | rest]
  defp comparable(modules), do: modules

  defp put_multi(env, base, children) do
    Enum.reduce(children, env, fn
      {:__aliases__, _, segs}, acc ->
        case List.last(segs) do
          as when is_atom(as) -> Map.put(acc, as, base ++ segs)
          _ -> acc
        end

      _, acc ->
        acc
    end)
  end

  @doc false
  def alias_as_opt([opts]) when is_list(opts) do
    Enum.find_value(opts, :none, fn
      {{:__block__, _, [:as]}, {:__aliases__, _, [as]}} when is_atom(as) -> {:ok, as}
      {:as, {:__aliases__, _, [as]}} when is_atom(as) -> {:ok, as}
      {{:__block__, _, [:as]}, _} -> :dynamic
      {:as, _} -> :dynamic
      _ -> nil
    end)
  end

  def alias_as_opt(_), do: :none

  defp bound_as(modules, opts) do
    case alias_as_opt(opts) do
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
  end

  defp define(env, [:"Elixir" | canonical], as) when canonical != [], do: Map.put(env, as, canonical)
  defp define(env, modules, as), do: Map.put(env, as, do_expand(env, modules))

  defp put_resolved(env, [:"Elixir" | canonical], as) when canonical != [], do: Map.put(env, as, canonical)
  defp put_resolved(env, modules, as), do: Map.put(env, as, modules)

  # no need to traverse ast if there are no aliases
  def expand(env, ast) when map_size(env) == 0, do: ast
  def expand(env, ast), do: expand_ast(env, ast)

  # Only expand the namespace to the left of `.{}` — child segments are relative to it,
  # not top-level aliases (e.g. `import Baz.{Bar, Qux}` must not expand `Bar` against `alias Foo.Bar`).
  defp expand_ast(env, {{:., dm, [{:__aliases__, nm, namespace}, :{}]}, cm, children}) do
    {{:., dm, [{:__aliases__, nm, do_expand(env, namespace)}, :{}]}, cm, children}
  end

  # Don't expand options like `as: MyBar` on `require`/`import` directives.
  defp expand_ast(env, {directive, meta, [target | rest]}) when directive in [:require, :import] do
    {directive, meta, [expand_ast(env, target) | rest]}
  end

  defp expand_ast(env, {:__aliases__, meta, modules}) do
    {:__aliases__, meta, do_expand(env, modules)}
  end

  defp expand_ast(env, {form, meta, args}) when is_list(args) do
    {expand_ast(env, form), meta, Enum.map(args, &expand_ast(env, &1))}
  end

  defp expand_ast(env, {a, b}), do: {expand_ast(env, a), expand_ast(env, b)}
  defp expand_ast(env, list) when is_list(list), do: Enum.map(list, &expand_ast(env, &1))
  defp expand_ast(_env, other), do: other

  @doc """
  Resolve just the leading module path of an `alias` directive against `env`.

  Unlike `expand/2`, this only rewrites the alias's own module path (and, for brace-multi forms,
  the namespace to the left of the `.{}`). Child segments of a `Foo.{Bar, Baz}` form are not
  aliases in their own right, so they're left untouched.
  """
  def dealias_directive(env, ast, opts \\ [])
  def dealias_directive(env, ast, _opts) when map_size(env) == 0, do: ast
  def dealias_directive(_env, {:alias, _, [{:__aliases__, _, [:"Elixir" | _]} | _]} = ast, _), do: ast

  def dealias_directive(env, {:alias, m, [{:__aliases__, am, modules} | rest]}, opts) do
    {:alias, m, [{:__aliases__, am, expand_alias_path(env, modules, opts)} | rest]}
  end

  def dealias_directive(env, {:alias, m, [{{:., dm, [{:__aliases__, nm, namespace}, :{}]}, cm, children}]}, opts) do
    {:alias, m, [{{:., dm, [{:__aliases__, nm, expand_alias_path(env, namespace, opts)}, :{}]}, cm, children}]}
  end

  def dealias_directive(_env, ast, _opts), do: ast

  defp expand_alias_path(env, modules, opts) do
    case do_expand(env, modules) do
      ^modules ->
        modules

      expanded ->
        if Access.get(opts, :disambiguate, false) do
          # After sorting, an alias like `B.E` (or `B, as: Other`) can end up below `alias A.B`
          # even though it was written first and meant top-level `B`. Prefix with `Elixir.` to preserve that meaning.
          [:"Elixir" | modules]
        else
          expanded
        end
    end
  end

  @doc """
  Returns `{:ok, name, target}` for `require Foo, as: Name`, which sets up an alias just like
  `alias Foo, as: Name`. `target` is `Foo` resolved against `env`, the alias env at the require.
  Returns `:none` for any other directive, or when the name or target isn't a static alias.
  """
  def require_as(env, {:require, _, [{:__aliases__, _, modules} | opts]}) do
    case alias_as_opt(opts) do
      {:ok, as} -> {:ok, as, canonical(do_expand(env, modules))}
      _ -> :none
    end
  end

  def require_as(_env, _ast), do: :none

  @doc """
  Records the aliases set up by any `require ..., as: Name` in `asts`.
  """
  def define_require_as(env, asts) when is_list(asts) do
    Enum.reduce(asts, env, fn ast, env ->
      case require_as(env, ast) do
        {:ok, as, target} -> Map.put(env, as, target)
        :none -> env
      end
    end)
  end

  defp canonical([:"Elixir" | canonical]) when canonical != [], do: canonical
  defp canonical(modules), do: modules

  @doc """
  Reconciles alias references in a directive that stays after `:alias` (such as `require`).

  Moving a directive below the final alias block can change what a module path resolves to:
  an earlier alias may have been shadowed later, or a later alias may shadow a previously
  unaliased leading segment. `final_envs` lists every alias env the directive can end up
  under. That is the env the alias block leaves, plus, when there are `require ..., as:`
  directives, that env with their bindings added, since sorting decides which requires come
  first. A path that resolves differently under any of them is replaced with the path it
  meant at `env_at_use`, prefixed with `Elixir.` when that path would itself be misread.
  """
  def reconcile_after_aliases(ast, env_at_use, final_envs) do
    if Enum.all?(final_envs, &(&1 == env_at_use)) do
      ast
    else
      do_reconcile_after_aliases(ast, env_at_use, final_envs)
    end
  end

  defp do_reconcile_after_aliases({directive, meta, [target | rest]}, env_at_use, final_envs)
       when directive in [:require, :import] do
    {directive, meta, [reconcile_ast(target, env_at_use, final_envs) | rest]}
  end

  defp do_reconcile_after_aliases(ast, env_at_use, final_envs) do
    reconcile_ast(ast, env_at_use, final_envs)
  end

  defp reconcile_ast({{:., dm, [{:__aliases__, nm, namespace}, :{}]}, cm, children}, env_at_use, final_envs) do
    {{:., dm, [{:__aliases__, nm, reconcile_path(namespace, env_at_use, final_envs)}, :{}]}, cm, children}
  end

  defp reconcile_ast({:__aliases__, meta, modules}, env_at_use, final_envs) do
    {:__aliases__, meta, reconcile_path(modules, env_at_use, final_envs)}
  end

  defp reconcile_ast({form, meta, args}, env_at_use, final_envs) when is_list(args) do
    {reconcile_ast(form, env_at_use, final_envs), meta, Enum.map(args, &reconcile_ast(&1, env_at_use, final_envs))}
  end

  defp reconcile_ast({a, b}, env_at_use, final_envs) do
    {reconcile_ast(a, env_at_use, final_envs), reconcile_ast(b, env_at_use, final_envs)}
  end

  defp reconcile_ast(list, env_at_use, final_envs) when is_list(list) do
    Enum.map(list, &reconcile_ast(&1, env_at_use, final_envs))
  end

  defp reconcile_ast(other, _env_at_use, _final_envs), do: other

  defp reconcile_path([:"Elixir" | _] = modules, _env_at_use, _final_envs), do: modules

  defp reconcile_path(modules, env_at_use, final_envs) do
    orig = do_expand(env_at_use, modules)

    cond do
      Enum.all?(final_envs, &same_target?(do_expand(&1, modules), orig)) -> modules
      Enum.all?(final_envs, &same_target?(do_expand(&1, orig), orig)) -> orig
      true -> [:"Elixir" | orig]
    end
  end

  # Single-step O(1) resolution against `env`, matching Elixir: a path's leading segment is replaced by
  # whatever it is aliased to, even when that is the path itself (after `alias A.A`, `A.A` means `A.A.A`).
  # Every entry in `env` is already canonical (resolved at the time it was defined), so we never
  # re-expand the resolved target. This avoids O(N^2) Macro.Env construction, and avoids
  # Elixir 1.15.x's recursive lookup hang on indirect self-aliases.
  defp do_expand(_env, [:"Elixir" | _] = modules), do: modules

  defp do_expand(env, [first | rest] = modules) do
    case Map.get(env, first) do
      nil ->
        modules

      resolved when is_list(resolved) ->
        if Enum.all?(modules, &is_atom/1) and expandable?(resolved) do
          resolved ++ rest
        else
          modules
        end

      _ ->
        modules
    end
  end

  # After `alias __MODULE__.Schemas`, `Schemas.User` expands to `__MODULE__.Schemas.User`, which is valid where
  # the alias was. Targets with any other non-atom segment (`unquote(...)` etc.) are left alone.
  defp expandable?([{:__MODULE__, _, ctx} | rest]) when is_atom(ctx), do: Enum.all?(rest, &is_atom/1)
  defp expandable?(resolved), do: Enum.all?(resolved, &is_atom/1)
end
