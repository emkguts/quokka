# Changelog

Quokka follows [Semantic Versioning](https://semver.org) and
[Common Changelog: Guiding Principles](https://common-changelog.org/#12-guiding-principles)

## v2.14.0 - 2026-12

### Breaking Change

Quokka no longer reads the `:elixir` requirement from your project's `mix.exs` to decide which version-dependent rewrites to apply. (Doing so required loading the Mix project, which slowed down formatting in language servers.) Instead, it now targets the Elixir version running the formatter (`System.version()`) unless you explicitly set `:elixir_version` in your `.formatter.exs`. Fixes [#170](https://github.com/emkguts/quokka/issues/170). ([#178](https://github.com/emkguts/quokka/pull/178))

If your project supports older Elixir versions than the one you format with (common for libraries), or your team formats on a mix of Elixir versions, pin `:elixir_version` to the oldest version you support. Otherwise you may get rewrites that need a newer Elixir (like `Enum.sum_by/2` on 1.18+ or `to_timeout/1` on 1.17+), and `mix format --check-formatted` can disagree between machines. It accepts a plain version or the same requirement string as your `mix.exs`:

```elixir
# .formatter.exs
[
  plugins: [Quokka],
  quokka: [elixir_version: "~> 1.15"]
]
```

### Improvements

- Support Elixir 1.20. ([#168](https://github.com/emkguts/quokka/pull/168))
- Rewrite `Enum.filter/2` piped into `length/1` or `Kernel.length/1` to `Enum.count/2`. ([#210](https://github.com/emkguts/quokka/pull/210))
- Fold a `Kernel` operator that starts a pipe back into an inline expression (e.g. `foo |> Kernel.||(bar) |> Enum.map(...)` becomes `(foo || bar) |> Enum.map(...)`). This applies to all `Kernel` infix/unary operators (`++`, `||`, `<>`, `/`, `-`, etc.), but only when the operator is the first function in the pipe, or when it ends a two-step pipe (e.g. `list |> Enum.sum() |> Kernel./(100)` becomes `Enum.sum(list) / 100`). `Kernel` operators in the middle of a longer pipe are left alone. ([#167](https://github.com/emkguts/quokka/pull/167), [#194](https://github.com/emkguts/quokka/pull/194), [#219](https://github.com/emkguts/quokka/pull/219))
- Fold a non-piped `Kernel` operator call back into an inline expression (e.g. `Kernel./(total, size)` becomes `total / size`, `Kernel.-(x)` becomes `-x`). This applies to all `Kernel` infix/unary operators, while operators in pipe position are left to the pipe-folding rewrite above. ([#167](https://github.com/emkguts/quokka/pull/167), [#219](https://github.com/emkguts/quokka/pull/219))
- Added rewrite for `Enum.reduce/3` when it can be replaced by a function from `Enum` module or `Map.new` ([#183](https://github.com/emkguts/quokka/pull/183), [#219](https://github.com/emkguts/quokka/pull/219))
- Support disabling Credo check via `:disabled` section of the configuration ([#189](https://github.com/emkguts/quokka/pull/189))
- Rewrite `Enum.map/2` or `Stream.map/2` followed by `Enum.sum/1` or `Enum.product/1` to `Enum.sum_by/2` or `Enum.product_by/2` on Elixir 1.18+; fuse a preceding `Map.values/1` into the aggregate function. ([#191](https://github.com/emkguts/quokka/pull/191), [#192](https://github.com/emkguts/quokka/pull/192), [#193](https://github.com/emkguts/quokka/pull/193))
- Rewrite `~w` sigils to literal lists (e.g. `~w(foo bar)a` becomes `[:foo, :bar]`). Sigils with interpolation or escape sequences are left alone. Disable it with `exclude: [:sigils]`. ([#204](https://github.com/emkguts/quokka/pull/204))
- Rewrite `Enum.zip/2` followed by `Enum.map/2` with a 2-tuple-destructuring mapper to `Enum.zip_with/3` (e.g. `a |> Enum.zip(b) |> Enum.map(fn {x, y} -> f(x, y) end)` becomes `Enum.zip_with(a, b, &f/2)`). Disable it with `exclude: [:inefficient_functions]`. ([#211](https://github.com/emkguts/quokka/pull/211))
- Rewrite `Enum.group_by/2` followed by `Map.new/2` that only counts each group (`fn {k, v} -> {k, length(v)} end` or `Enum.count(v)`) to `Enum.frequencies_by/2`, in both pipe and nested-call forms. `Enum.group_by/3` is left alone. Disable it with `exclude: [:inefficient_functions]`. ([#212](https://github.com/emkguts/quokka/pull/212))
- Rewrite `Map.new(Enum.map(enum, mapper))` to `Map.new(enum, mapper)` (also for `Keyword.new`, `MapSet.new` and `Stream.map`), matching the existing rewrite of the piped form. ([#213](https://github.com/emkguts/quokka/pull/213))
- Combine `or`/`||` chains of `String.starts_with?/2`, `String.ends_with?/2`, or `String.contains?/2` on the same subject into a single call with a list of patterns (e.g. `String.starts_with?(foo, "bar") or String.starts_with?(foo, "baz")` becomes `String.starts_with?(foo, ["bar", "baz"])`). Only literal patterns are combined. Disable it with `exclude: [:inefficient_functions]`. ([#169](https://github.com/emkguts/quokka/pull/169), [#218](https://github.com/emkguts/quokka/pull/218))
- Rewrite consecutive piped `Map.put/3` calls with distinct atom keys to a single `Map.merge/2` (e.g. `map |> Map.put(:a, 1) |> Map.put(:b, 2)` becomes `Map.merge(map, %{a: 1, b: 2})`). Puts with dynamic keys aren't combined, and a key is never merged past a later put of the same key. Disable it with `exclude: [:inefficient_functions]`. ([#215](https://github.com/emkguts/quokka/pull/215), [#221](https://github.com/emkguts/quokka/pull/221))

### Fixes

- Fix attribute lifting inside `quote` producing code that doesn't compile. [#205](https://github.com/emkguts/quokka/pull/205)
- Only lift attribute values that mean the same thing outside the module or `quote` (literals, lists, and module names). Other attributes keep the original directive order. [#205](https://github.com/emkguts/quokka/pull/205)
- `exclude: [:inefficient_functions]` now correctly disables folding `Enum.map/2` or `Stream.map/2` into piped `Map.new`, `Keyword.new`, `MapSet.new`, and `Enum.into` calls, matching the new nested constructor rewrite. These piped rewrites previously ran even with this exclusion. ([#213](https://github.com/emkguts/quokka/pull/213))
- Keep comments with their statements when `:configs` sorts `config/*.exs` files. Comments no longer land inside another statement's keyword list or get separated from the statement they describe, and standalone comment blocks stay intact, moving with the statement above them. Fixes [#198](https://github.com/emkguts/quokka/issues/198). ([#207](https://github.com/emkguts/quokka/pull/207))
- Read Credo checks added via the `extra` section of `.credo.exs` when there's no `enabled` section. Fixes [#200](https://github.com/emkguts/quokka/issues/200). ([#201](https://github.com/emkguts/quokka/pull/201))
- Stop rewriting `with true <- x, do: body` to `if x, do: body`. That rewrite changed semantics: `with` returns the unmatched value (`false`, `:foo`, etc.) while `if` treats the head as truthy/falsey. Fixes [#187](https://github.com/emkguts/quokka/issues/187). ([#188](https://github.com/emkguts/quokka/pull/188))
- Fix captures of special forms being rewritten to invalid name + arity captures. (`&<<&1>>` and `&{&1}` were styled as `&<<>>/1` and `&{}/1`, which are both invalid.) ([#203](https://github.com/emkguts/quokka/pull/203))
- Only rewrite `Repo.one(query)` to `Repo.exists?(query)` (in `assert`, `refute`, `if`, and `unless`, piped or not) when the query is visibly built from a schema, like `User`, `from(u in User, where: ...)`, or `User |> where(...)`, with no `select` or `select_merge`. Queries held in variables, returned from other functions, or with an explicit `select` may return `false` or `nil` for a row that exists, where `Repo.exists?` would return `true`. ([#186](https://github.com/emkguts/quokka/pull/186))
- Fix alias sorting changing which module an alias refers to. An alias that builds on an earlier one (e.g. `alias Foo.Bar` followed by `alias Bar.Baz`, which really means `Foo.Bar.Baz`) is now expanded to its full name before sorting, and an `Elixir.` prefix is added only when it's needed to keep the original meaning. Fixes [#179](https://github.com/emkguts/quokka/issues/179). ([#180](https://github.com/emkguts/quokka/pull/180), [#185](https://github.com/emkguts/quokka/pull/185))
- Fix alias lifting rewriting module references inside `quote` blocks, which could break code generated by macros. ([#182](https://github.com/emkguts/quokka/pull/182))
- Fix captures with an anonymous argument as the receiver being rewritten to an invalid capture (`& &1.run(&2)` was styled as `& &1.run/2`). Fixes [#176](https://github.com/emkguts/quokka/issues/176). ([#177](https://github.com/emkguts/quokka/pull/177))
- Fix autosort moving a key's leading comment to the top of the map when the key is sorted to a later position. The comment now stays with its key. ([#163](https://github.com/emkguts/quokka/pull/163))
- Honor disabling `Credo.Check.Refactor.NegatedConditionsWithElse` in `.credo.exs`. Quokka previously rewrote negated conditions with `else` even when the check was disabled. ([#190](https://github.com/emkguts/quokka/pull/190))
- Fix `mix format` crashing with a `FunctionClauseError` when there are several `.credo.exs` files in the directory tree that use `checks: %{extra: [...]}` (for instance, a git worktree nested inside the repo). Fixes [#199](https://github.com/emkguts/quokka/issues/199). ([#202](https://github.com/emkguts/quokka/pull/202))
>>>>>>> 64dcfb2 (Docs cleanup per @neilberkman)

## [2.13.1] - 2026-05-19

### Fixes

- Fix `Enum.reduce/3` in a pipe being incorrectly rewritten to a nonexistent two-argument `Enum.sum` call. Piped `lhs |> Enum.reduce(acc, reducer)` was styled as `Enum.reduce/2` and could emit invalid `Enum.sum(acc)` when the reducer was a simple sum. Fixes [#160](https://github.com/smartrent/quokka/issues/160).
- Fix autosort stealing comments from earlier in the module when sorting multi-line maps. Comments such as `# credo:disable-for-next-line` in unrelated code could be detached from the lines they suppress. Fixes [#161](https://github.com/smartrent/quokka/issues/161).

## [2.13.0] - 2026-05-18

### Breaking Changes

- Sorting is now split into two independent mechanisms. See [Autosort](docs/autosort.md#autosort-vs-quokkasort) for the full comparison.
  - **Config autosort** (maps, defstructs, schemas): controlled by `autosort: [...]` and the `:autosort` style in `:only` or `:exclude`.
  - **`# quokka:sort`** (per-value, opt-in): always runs; not affected by `:only`, `:exclude`, or `exclude: [:autosort]`.
- If you use `:only` or `:exclude` to limit which styles run, replace `:comment_directives` with `:autosort` to control config-driven sorting. The `autosort: [...]` option is unchanged.

### Improvements

- Added support for plugins; see `Quokka.Plugin` docs for details on creating your own formatting rules.
- Overhaul config-driven autosort: extracted into a dedicated style with [its own docs](docs/autosort.md). Maps with comments are now autosorted (comments stay with their keys). Use `# quokka:skip-sort` on the line above a value to opt out.
- Support `# quokka:sort` for struct field keys in `@type` definitions (e.g. `@type t :: %__MODULE__{...}`).
- Respect Credo's `Credo.Check.Readability.OnePipePerLine` — breaks pipe chains so each `|>` is on its own line when the check is enabled.
- Respect Credo's `Credo.Check.Refactor.CondStatements` configuration. Set the check to `false` to disable `cond` simplification.
- Module directive skip comments (`# quokka:skip-module-directives`, `# quokka:skip-module-directive-reordering`, etc.) now work inside `defimpl` blocks. Module directives in `defimpl` and `defprotocol` are reordered when no skip comment is present.
- Respect Credo's `Credo.Check.Readability.StrictModuleLayout` `ignore_module_attributes` and `ignore: [:module_attribute]` options. When a module contains an ignored module attribute, Quokka preserves the original directive order for that module rather than hoisting directives above the attribute (which could be referenced by an earlier-ordered directive such as `@moduledoc`). Fixes [#137](https://github.com/smartrent/quokka/issues/137).
- Rewrite `Enum.reduce/2,3` calls that simply sum their two arguments to `Enum.sum/1` (part of inefficient function rewrites).
- Rewrite `Enum.drop/2` + `Enum.take/2` to `Enum.slice/3` when both arguments are non-negative integer literals (part of inefficient function rewrites).

### Fixes

- Fix alias duplication in `# quokka:skip-module-directive-reordering` mode when an existing alias was also referenced from non-alias content.
- Fix crash when formatting empty modules (e.g. a `defmodule` with no body inside a quote block).
- Fix autosort so comments above map keys are preserved correctly after sorting.

### Deprecations

- `:comment_directives` is no longer a valid `:only` or `:exclude` style. Use `:autosort` to control config-driven sorting instead. `# quokka:sort` always runs and cannot be disabled. `exclude: [:comment_directives]` has no effect and logs a warning; `only: [:comment_directives]` no longer enables config autosort — add `:autosort` if you need it.

## [2.12.1] - 2025-02-12

### Fixes

- Fix crash when checking pipe start validity

## [2.12.0] - 2026-02-08

### Breaking Changes

- Multi-alias sorting now matches Credo.Check.Readability.AliasOrder behavior by comparing the first child's full path instead of parent module only. This fixes compatibility with Credo 1.7.13+, which fixed a bug that now properly checks multi-alias ordering. Projects using Credo 1.7.12 or earlier may see new alias ordering changes when formatting. Upgrading to Credo 1.7.13+ is recommended for proper alias order checking.

### Improvements

- Automatically fix `Credo.Check.Refactor.UtcNowTruncate` by rewriting `DateTime.utc_now() |> DateTime.truncate(precision)` to `DateTime.utc_now(precision)`.
- Transform `Timex.today()` to `Date.utc_today()`.
- Rewrite `Map/Keyword.get(lhs, key, nil)` to `Map/Keyword.get(lhs, key)`.
- Consecutive `Keyword.drop` or `Keyword.delete` rewrite to `Keyword.drop` as part of inefficient function rewrites.
- Respect Credo's NegativeConditionsWithElse configuration.
- Add comment directive `# quokka:skip-module-directive-reordering` for skipping module directive reordering to skip module directive reordering but still lift aliases, multi-alias expansion, etc.
- Support piped function exclusions in SinglePipe rewrite. 
- Support rewriting pipes within a `case ... do` block to instead pipe into case. Add `exclude: [:pipe_into_case]` to opt out of this behavior.

### Fixes

- Fix invalid inefficient function rewrites on Map.reduce arguments.
- Sort nested module directives (e.g., `alias A.{B, E, C}` will be sorted to `alias A.{B, C, E}`).

### Upgrades

- Upgrade credo to 1.7.16
- Add Elixir 1.19.1 and OTP 28.1.1 to CI checks

### Deprecations

- Soft deprecate `quokka:skip-module-reordering` in favor of `quokka:skip-module-directives`.

## [2.11.2] - 2025-08-27

### Fixes

- Fix crash in sorting when schema definition occurs through a macro.

## [2.11.1] - 2025-08-26

### Fixes

- Improved error handling
- Handle rewriting anonymous function captures of variables

## [2.11.0] - 2025-08-20

### Improvements

- Support `:only` config option for `Credo.Check.Design.AliasUsage`.
- Rewrite multiple `Map.delete` to `Map.drop`.
- Rewrite `&my_func(&1)` => `&my_func/1` where relevant.
- Rewrite `Enum.filter(fun) |> List.first([default])` => `Enum.find([default], fun)`

### Fixes

- Set default Elixir version as empty string for language server compatibility.
- Do not dealias within moduledocs depending on the module layout order.
- Properly autosort embedded schema.
- Strict module layout styling fail for non-existent keys.

## [2.10.0] - 2025-07-29

### Improvements

- Rewrite `refute not` => `assert`

## [2.9.1] - 2025-07-13

### Fixes

- Include ranges in numeric sorting.

## [2.9.0] - 2025-07-13

### Improvements

- Rewrite inefficient Repo existence checks (`Repo.one` => `Repo.exists?` where appropriate)

#### New rewrite type: tests

Quokka will style your tests. For now, the main rewrite is `assert not` gets rewritten to `refute`. If you don't want this rewrite, add `exclude: [:tests]`.

### Fixes

- In autosort, sort numeric keys naturally (ie, 1, 2, 10 instead of 1, 10, 2).
- Update mix.exs changelog link to use hexdocs.

## [2.8.1] - 2025-07-07

### Fixes

- Don't fail when credo not used in project.

## [2.8.0] - 2025-07-01

### Improvements

- Leverage the Elixir version in the project to determine deprecation rewrites (instead of system version).
- Add `exclude: [nums_with_underscores]` config to ignore numbers with underscores. (Don't style 100_00 as 10_000).
- Add `exclude: [:autosort_ecto]` config to skip autosorting within Ecto queries.
- Rewrite ExpensiveEmptyEnumCheck for Enum.count/2 (previously only supported Enum.count/1)
- Rewrite ExpensiveEmptyEnumCheck in guards
- Autosort efficiency improvements

### Fixes

- Run formatter on ignored files. Previously, ignored files weren't getting formatted by default formatter.
- Add changelog to Hex package metadata

### Deprecations

- `piped_function_exclusions` is now deprecated. Use `exclude: [piped_functions: []]`
- `inefficient_function_rewrites` is now deprecated. Use `exclude: [inefficient_functions]`

## [2.7.1] - 2025-06-16

### Fixes

- Don't rewrite length() inside guard statements
- Don't add additional line to blank files (fixes issue Credo.Check.Readability.RedundantBlankLines for whitespace only files)

## [2.7.0] - 2025-06-15

### Improvements

- Add rewrites for ExpensiveEmptyEnumCheck

## [2.6.0] - 2025-04-17

### Improvements

- Use the elixir version from `mix.exs` instead of the system version, since these two might not always match, especially if you work in many different repos.

## [2.5.2] - 2025-04-09

### Fixes

- Don't throw errors when styling an empty module

## [2.5.1] - 2025-04-09

### Fixes

- Fix pipe chain start with alias lifting exceptions. When an alias is excluded from lifting, it was not properly identifying invalid pipe chain start.

## [2.5.0] - 2025-04-01

### Improvements

- `if`: drop empty `do` bodies like `if a, do: nil, else: b` => `if !a, do: b`
- `to_timeout/1` rewrites to use the next largest unit in some simple instances

  ```elixir
  # before
  to_timeout(second: 60 * m)
  to_timeout(day: 7)
  # after
  to_timeout(minute: m)
  to_timeout(week: 1)
  ```

### Fixes

- fixed crash when `Credo.Check.Design.AliasUsage` opts `excluded_namespaces` and `excluded_lastnames` were provided.
- fixed quokka raising when encountering invalid function definition ast

## [2.4.1] - 2025-03-11

### Fixes

- Change default schema autosort order to put fields first. When fields don't come first, this can cause errors because some association fields require the field already being defined.

## [2.4.0] - 2025-03-10

### Improvements

- Add option to autosort schemas. `:schema` is now a supported option in `autosort`. Furthermore, order can be specified as `autosort: [schema: [:field, :many_to_many, :has_many, ...]]`.

## [2.3.1] - 2025-03-06

### Fixes

- Fix alias lifting when a variable matches the directive. Before, if you named a variable `import` or `use` (why would you do that?), it would break the alias lifting.

## [2.3.0] - 2025-03-06

### Improvements

Credo doesn't warn about alias lifting for `behaviour, use, import` directives (unless there are aliases inside opts). Therefore, to match credo:

- Don't lift `behaviour` aliases at all.
- Only lift `use` and `import` aliases if they were going to be lifted anyways (credo wouldn't yell either way, but it seems sensible to lift an alias if it's already lifted).

## [2.2.0] - 2025-03-04

### Improvements

- Check `.formatter.exs` for `line_length` config. Use the minimum of the credo and formatter `line_length`.

### Fixes

- Do not sort `use` directives. Some `use` directives depend on others coming first, so sorting them can break code. This bug was introduced in 2.1.0.

## [2.1.0] - 2025-03-02

### Improvements

#### New options

- `autosort`: Sort all maps and/or defstructs in your codebase. Quokka will skip sorting maps that have comments inside them, though sorting can still be forced with `# quokka:sort`

- `piped_function_exclusions` allows you to specify certain functions that won't be rewritten into a pipe. Particularly good for things like Ecto's `subquery` macro. Example:

```elixir
# Before
subquery(
  base_query()
  |> select([:id, :name])
  |> where([_, id], id > 100)
  |> limit(1)
)
```

would normally be rewritten to:

```elixir
  base_query()
  |> select([:id, :name])
  |> where([_, id], id > 100)
  |> limit(1)
  |> subquery()
```

but with the option set like this, it will not be rewritten:

```elixir
# .formatter.exs
quokka: [
  piped_function_exclusions: [:"Ecto.Query.subquery"]
]
```

#### Deprecations

- For elixir 1.18 and above, Quokka will rewrite `%Foo{x | y} => %{x | y}`
- For elixir 1.17 and above, Quokka will replace `:timer.units(x)` with `to_time(unit: x)`

### Fixes

- Lift aliases that were already lifted
- Lift aliases from inside module directives like `use` if the directive type comes after the alias.
- `with` redundant body + non-arrow behind redundant clause

## [2.0.0] - 2025-02-20

### Improvements

#### Configuration filtering with :only and :exclude

Quokka now supports filtering which rewrites to apply using the `:only` and `:exclude` configuration options. This allows teams to gradually adopt Quokka's rewrites by explicitly including or excluding specific ones.

Example configuration in `.formatter.exs`:

```elixir
[
  # Only apply these specific rewrites
  only: [:pipes, :aliases, :line_length],

  # Or exclude specific rewrites
  exclude: [:sort_directives]
]
```

See the documentation for a complete list of available rewrite options.

### Breaking Changes

- Removed `newline_fixes_only` configuration option in favor of using `only: [:line_length]`
- Removed `reorder_configs` configuration option in favor of using `only: [:configs]`
- Removed `rewrite_deprecations` configuration option in favor of using `only: [:deprecations]`

## [1.1.0] - 2025-02-14

### Improvements

#### Line length formatting only

In order to phase this into large codebases, Quokka now supports formatting only the line length, the idea being that it is easier to review a diff where one commit is just compressing vertical code and the following is the substantive rewrites -- aka the rewrites that change the AST. In order to use this feature, use `newline_fixes_only: true | false` in the config.

##### `# quokka:sort` Quokka's first comment directive

Quokka will now keep a user-designated list or wordlist (`~w` sigil) sorted as part of formatting via the use of comments. Elements of the list are sorted by their string representation. It also works with maps, key-value pairs (sort by key), and `defstruct`, and even arbitrary ast nodes with a `do end` block.

The intention is to remove comments to humans, like `# Please keep this list sorted!`, in favor of comments to robots: `# quokka:sort`. Personally speaking, Quokka is much better at alphabetical-order than I ever will be.

To use the new directive, put it on the line before a list or wordlist.

This example:

```elixir
# quokka:sort
[:c, :a, :b]

# quokka:sort
~w(a list of words)

# quokka:sort
@country_codes ~w(
  en_US
  po_PO
  fr_CA
  ja_JP
)

# quokka:sort
a_var =
  [
    Modules,
    In,
    A,
    List
  ]

  # quokka:sort
  my_macro "some arg" do
    another_macro :q
    another_macro :w
    another_macro :e
    another_macro :r
    another_macro :t
    another_macro :y
  end
```

Would yield:

```elixir
# quokka:sort
[:a, :b, :c]

# quokka:sort
~w(a list of words)

# quokka:sort
@country_codes ~w(
  en_US
  fr_CA
  ja_JP
  po_PO
)

# quokka:sort
a_var =
  [
    A,
    In,
    List,
    Modules
  ]

# quokka:sort
my_macro "some arg" do
  another_macro :e
  another_macro :q
  another_macro :r
  another_macro :t
  another_macro :w
  another_macro :y
end
```

#### Other improvements

- General improvements around conflict detection, lifting in more correct places and fewer incorrect places.
- Use knowledge of existing aliases to shorten invocations.

  example:
  alias A.B.C

        A.B.C.foo()
        A.B.C.bar()
        A.B.C.baz()

  becomes:
  alias A.B.C

        C.foo()
        C.bar()
        C.baz()

- Config Sorting: improve comment handling when only sorting a few nodes.
- Pipes: pipe-ifies when first arg to a function is a pipe. reach out if this happens in unstylish places in your code.
- Pipes: unpiping assignments will make the assignment one-line when possible
- Deprecations: 1.18 deprecations
  - `List.zip` => `Enum.zip`
  - `first..last = range` => `first..last//_ = range`

### Fixes

- Support the credo config of the format `checks: %{enabled: [...], disabled: [...]}`, whereas previously it expected `checks: [...]}`
- Pipes: optimizations are less likely to move comments
- Don't pipify when the call is itself in a pipe (aka don't touch a |> b(c |> d() |>e()) |> f())

## [1.0.0] - 2025-02-10

Quokka is inspired by the wonderful [`elixir-styler`](https://github.com/adobe/elixir-styler) :heart:

It maintains the same directive that consistent coding standards can help teams
iterate quickly, but allows a few more affordances
[via `.credo.exs` configuration](https://hexdocs.pm/credo/config_file.html).
This allows users with an already fine-tuned `.credo.exs` config to enjoy
the automatic rewrites and strong opinions of Quokka

More details about specific Credo rewrites and their configurability can be
found in [Quokka: Credo inspired rewrites](https://hexdocs.pm/quokka/readme.html#credo-inspired-rewrites).

Adoption of opinionated code changes can be hard in larger code bases, so
Quokka allows a few configuration options in `.formatter.exs` to help
isolate big sets of potentially controversial or code breaking changes that
may need time for adoption. However, these may be removed in a future release.
See [Quokka: Configuration](https://hexdocs.pm/quokka/readme.html#configuration)
for more details.
