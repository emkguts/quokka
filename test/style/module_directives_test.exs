# Copyright 2024 Adobe. All rights reserved.
# Copyright 2025 SmartRent. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

defmodule Quokka.Style.ModuleDirectivesTest do
  @moduledoc false
  use Quokka.StyleCase, async: true
  use Mimic

  setup do
    stub(Quokka.Config, :rewrite_multi_alias?, fn -> true end)
    stub(Quokka.Config, :zero_arity_parens?, fn -> true end)

    stub(Quokka.Config, :strict_module_layout_order, fn ->
      [
        :shortdoc,
        :moduledoc,
        :behaviour,
        :use,
        :import,
        :alias,
        :require
      ]
    end)

    :ok
  end

  describe "skip comment" do
    test "skips module reordering" do
      assert_style("""
      defmodule Foo do
        # quokka:skip-module-directives
        @behaviour Lawful
        require A
        alias A.{A, B}

        use B

        def c(x), do: y

        import C
        @behaviour Chaotic
        @doc "d doc"
        def d() do
          alias X.X
          alias H.H

          alias Z.Z
          import Ecto.Query
          X.foo()
        end

        @shortdoc "it's pretty short"
        import A
        alias C.C
        alias D.D

        require C
        require B

        use A

        alias C.C
        alias A.A

        @moduledoc "README.md"
                   |> File.read!()
                   |> String.split("<!-- MDOC !-->")
                   |> Enum.fetch!(1)
      end
      """)
    end

    test "skip-module-reordering (deprecated) skips module reordering" do
      assert_style("""
      defmodule Foo do
        # quokka:skip-module-reordering
        @behaviour Lawful
        require A
        alias A.{A, B}

        use B

        def c(x), do: y

        import C
      end
      """)
    end

    test "skip-module-directive-reordering: expands but doesn't sort" do
      assert_style(
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          alias D.D
          alias A.{C, B}
          import Z
          import A
          require Y
          require X
        end
        """,
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          alias D.D
          alias A.C
          alias A.B
          import Z
          import A
          require Y
          require X
        end
        """
      )
    end

    test "skip-module-directive-reordering: preserves order with mixed directives" do
      assert_style(
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          @behaviour Lawful
          require A
          alias D.D
          alias A.{C, B}

          use B

          def c(x), do: y

          import C
          @behaviour Chaotic
          import A
          alias E.E

          use A
        end
        """,
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          @behaviour Lawful
          require A
          alias D.D
          alias A.C
          alias A.B

          use B

          def c(x), do: y

          import C
          @behaviour Chaotic
          import A
          alias E.E

          use A
        end
        """
      )
    end

    test "skip-module-directive-reordering: preserves brace order when multi-alias not expanded" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style("""
      defmodule Foo do
        # quokka:skip-module-directive-reordering
        alias D.D
        alias A.{C, B}
        import Z
        import A
      end
      """)
    end

    test "skip-module-directive-reordering: preserves function calls between directives" do
      assert_style(
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          setup_config()

          use SomeLibrary

          configure_feature(:enabled)

          @moduledoc \"\"\"
          This module needs setup_config() before use.
          \"\"\"

          alias MyApp.Thing
          import OtherModule
        end
        """,
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          setup_config()

          use SomeLibrary

          configure_feature(:enabled)

          @moduledoc \"\"\"
          This module needs setup_config() before use.
          \"\"\"

          alias MyApp.Thing
          import OtherModule
        end
        """
      )
    end

    test "skip-module-directive-reordering: lifts aliases when appropriate" do
      # Use a long namespace that would normally trigger alias lifting
      assert_style(
        """
        defmodule Foo do
          some_macro()

          # quokka:skip-module-directive-reordering
          use SomeLibrary

          def foo, do: MyApp.Services.Authentication.User.create()
          def bar, do: MyApp.Services.Authentication.User.delete()
          def baz, do: MyApp.Services.Authentication.User.update()
          def qux, do: MyApp.Services.Authentication.User.find()
        end
        """,
        """
        defmodule Foo do
          some_macro()

          # quokka:skip-module-directive-reordering
          use SomeLibrary

          alias MyApp.Services.Authentication.User

          def foo(), do: User.create()
          def bar(), do: User.delete()
          def baz(), do: User.update()
          def qux(), do: User.find()
        end
        """
      )
    end

    test "skip-module-directive-reordering: inserts lifted aliases next to existing aliases" do
      assert_style(
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          use SomeLibrary

          some_macro()

          alias MyApp.Thing

          def foo, do: MyApp.Services.Authentication.User.create()
          def bar, do: MyApp.Services.Authentication.User.delete()
          def baz, do: MyApp.Services.Authentication.User.update()
          def qux, do: MyApp.Services.Authentication.User.find()
        end
        """,
        """
        defmodule Foo do
          # quokka:skip-module-directive-reordering
          use SomeLibrary

          some_macro()

          alias MyApp.Thing
          alias MyApp.Services.Authentication.User

          def foo(), do: User.create()
          def bar(), do: User.delete()
          def baz(), do: User.update()
          def qux(), do: User.find()
        end
        """
      )
    end

    test "skip-module-directive-reordering: works in a sibling defprotocol" do
      assert_style(
        """
        defmodule Foo do
        end

        defprotocol Foo.Protocol do
          # quokka:skip-module-directive-reordering
          import Z
          import A
        end
        """,
        """
        defmodule Foo do
        end

        defprotocol Foo.Protocol do
          # quokka:skip-module-directive-reordering
          import Z
          import A
        end
        """
      )
    end

    test "reorders directives in defimpl and defprotocol without skip comment" do
      assert_style(
        """
        defimpl Foo, for: Atom do
          require My.Fancy.Module
          import My.Fancy.Module, only: [:fancy_fun, 1]
        end
        """,
        """
        defimpl Foo, for: Atom do
          import My.Fancy.Module, only: [:fancy_fun, 1]

          require My.Fancy.Module
        end
        """
      )

      assert_style(
        """
        defprotocol Foo.Protocol do
          import Z
          import A
        end
        """,
        """
        defprotocol Foo.Protocol do
          import A
          import Z
        end
        """
      )
    end

    test "skip-module-directive-reordering: in defimpl does not skip defmodule reordering" do
      assert_style(
        """
        defmodule Foo do
          import Z
          import A
        end

        defimpl Foo, for: Atom do
          # quokka:skip-module-directive-reordering
          require My.Fancy.Module
          import My.Fancy.Module, only: [:fancy_fun, 1]
        end
        """,
        """
        defmodule Foo do
          import A
          import Z
        end

        defimpl Foo, for: Atom do
          # quokka:skip-module-directive-reordering
          require My.Fancy.Module
          import My.Fancy.Module, only: [:fancy_fun, 1]
        end
        """
      )
    end
  end

  describe "defmodule features" do
    test "handles module with no directives" do
      assert_style("""
      defmodule Test do
        def foo(), do: :ok
      end
      """)
    end

    test "handles dynamically generated modules" do
      assert_style("""
      Enum.each(testing_list, fn test_item ->
        defmodule test_item do
        end
      end)
      """)
    end

    test "module with single child" do
      assert_style(
        """
        defmodule ATest do
          alias Foo.{A, B}
        end
        """,
        """
        defmodule ATest do
          alias Foo.A
          alias Foo.B
        end
        """
      )
    end

    test "adds moduledoc" do
      assert_style(
        """
        defmodule DocsOnly do
          @moduledoc "woohoo"
        end
        """,
        """
        defmodule DocsOnly do
          @moduledoc "woohoo"
        end
        """
      )

      assert_style("""
      defmodule Foo do
        use Bar
      end
      """)

      assert_style(
        """
        defmodule Foo do
          alias Foo.{Bar, Baz}
        end
        """,
        """
        defmodule Foo do
          alias Foo.Bar
          alias Foo.Baz
        end
        """
      )

      assert_style(
        """
        defmodule A do
          defmodule B do
            :literal
          end

        end
        """,
        """
        defmodule A do
          defmodule B do
            :literal
          end
        end
        """
      )
    end

    test "skips keyword defmodules" do
      assert_style("defmodule Foo, do: use(Bar)")
    end

    test "doesn't add moduledoc to modules of specific names" do
      for verboten <- ["Test", "Mixfile", "Controller", "Endpoint", "Repo", "Router", "Socket", "View", "HTML", "JSON"] do
        assert_style("""
        defmodule A.B.C#{verboten} do
          @shortdoc "Don't change me!"
        end
        """)
      end
    end

    test "groups directives in order" do
      # `alias C.C` and `alias A.A` are each written twice. The second of each resolves through the
      # first (`C` is already `C.C`), so Elixir ends the block with `C` as `C.C.C` and `A` as `A.A.A`.
      # `require C` sits between the two `alias C.C` lines, so it means `C.C`.
      assert_style(
        """
        defmodule Foo do
          @behaviour Lawful
          require A
          alias A.A

          use B

          def c(x), do: y

          import C
          @behaviour Chaotic
          @doc "d doc"
          def d do
            alias X.X
            alias H.H

            alias Z.Z
            import Ecto.Query
            X.foo()
          end
          @shortdoc "it's pretty short"
          import A
          alias C.C
          alias D.D

          require C
          require B

          use A

          alias C.C
          alias A.A

          @moduledoc "README.md"
                     |> File.read!()
                     |> String.split("<!-- MDOC !-->")
                     |> Enum.fetch!(1)
        end
        """,
        """
        defmodule Foo do
          @shortdoc "it's pretty short"
          @moduledoc "README.md"
                     |> File.read!()
                     |> String.split("<!-- MDOC !-->")
                     |> Enum.fetch!(1)
          @behaviour Chaotic
          @behaviour Lawful

          use B
          use A.A

          import A.A
          import C

          alias A.A.A
          alias C.C.C
          alias D.D

          require B
          require Elixir.A
          require Elixir.C.C

          def c(x), do: y

          @doc "d doc"
          def d() do
            import Ecto.Query

            alias H.H
            alias X.X
            alias Z.Z

            X.foo()
          end
        end
        """
      )
    end

    test "does not dealias attr directives if not needed" do
      stub(Quokka.Config, :strict_module_layout_order, fn ->
        [
          :alias,
          :behaviour,
          :moduledoc,
          :shortdoc
        ]
      end)

      assert_style("""
      defmodule Foo do
        alias Foo.Bar

        @behaviour Bar

        @moduledoc "This module \#{Bar}"

        @shortdoc "This module \#{Bar}"
      end
      """)
    end

    test "handles custom order with non-existent keys" do
      stub(Quokka.Config, :strict_module_layout_order, fn ->
        [
          :shortdoc,
          :moduledoc,
          :callback,
          :behaviour,
          :use,
          :import,
          :alias,
          :require
        ]
      end)

      assert_style(
        """
        defmodule Foo do
          alias A.A
          use B
          @moduledoc "test"
          @shortdoc "short"
        end
        """,
        """
        defmodule Foo do
          @shortdoc "short"
          @moduledoc "test"
          use B

          alias A.A
        end
        """
      )
    end
  end

  describe "credo ignore_module_attributes" do
    test "preserves order when an ignored attribute is present" do
      stub(Quokka.Config, :strict_module_layout_ignored_module_attributes, fn -> [:command] end)

      assert_style("""
      defmodule Mix.Tasks.Foo do
        @command [
          options: [
            since: [
              default: &__MODULE__.default_opt/1,
              default_doc: "Defaults to six months ago"
            ]
          ]
        ]

        @moduledoc \"\"\"
        Foo

        \#{CliMate.CLI.format_usage(@command, format: :moduledoc)}
        \"\"\"

        use Mix.Task

        alias CliMate.CLI

        def run(argv) do
          CLI.parse_or_halt!(argv, @command)
        end

        def default_opt(:since) do
          Date.utc_today() |> Date.shift(month: -6)
        end
      end
      """)
    end

    test "preserves order when :module_attribute is in :ignore" do
      stub(Quokka.Config, :strict_module_layout_ignore, fn -> [:module_attribute] end)

      assert_style("""
      defmodule Foo do
        @command [key: :value]

        @moduledoc \"\"\"
        Uses \#{inspect(@command)}
        \"\"\"

        use SomeLib
      end
      """)
    end

    test "still reorders when no ignored attribute is in the module" do
      stub(Quokka.Config, :strict_module_layout_ignored_module_attributes, fn -> [:unused] end)

      assert_style(
        """
        defmodule Foo do
          use Bar
          @moduledoc "test"
        end
        """,
        """
        defmodule Foo do
          @moduledoc "test"
          use Bar
        end
        """
      )
    end
  end

  describe "strange parents!" do
    test "regression: only triggers on SpecialForms, ignoring functions and vars" do
      assert_style("def foo(alias), do: Foo.bar(alias)")

      assert_style("""
      defmodule Foo do
        @moduledoc false
        @spec import(any(), any(), any()) :: any()
        def import(a, b, c), do: nil
      end
      """)
    end

    test "anonymous function" do
      assert_style("fn -> alias A.{C, B} end", """
      fn ->
        alias A.B
        alias A.C
      end
      """)
    end

    test "quote do with one child" do
      assert_style(
        """
        quote do
          alias A.{C, B}
        end
        """,
        """
        quote do
          alias A.B
          alias A.C
        end
        """
      )
    end

    test "quote do with multiple children" do
      assert_style("""
      quote do
        import A
        import B
      end
      """)
    end

    test "empty defmodule inside quote do...end does not crash" do
      assert_style("""
      ast =
        quote do
          defmodule Foo.Bar.Baz do
          end
        end
      """)
    end
  end

  describe "directive sort/dedupe/expansion" do
    test "isn't fooled by function names" do
      assert_style(
        """
        def import(foo) do
          import B

          import A
        end
        """,
        """
        def import(foo) do
          import A
          import B
        end
        """
      )
    end

    test "handles a lonely lonely directive" do
      assert_style("import Foo")
    end

    test "sorts, dedupes & expands require/import while respecting groups" do
      for d <- ["require", "import"] do
        assert_style(
          """
          #{d} D.D
          #{d} A.{B}
          #{d} A.{
            A.A,
            B,
            C
          }
          #{d} A.B

          #{d} B.B
          #{d} A.A
          """,
          """
          #{d} A.A
          #{d} A.A.A
          #{d} A.B
          #{d} A.C
          #{d} B.B
          #{d} D.D
          """
        )
      end
    end

    test "sorts, dedupes & expands aliases while respecting groups and dependencies" do
      # `alias A.{A.A, B, C, D}` binds `A` to `A.A.A`, so the later `alias A.B` resolves to
      # `A.A.A.B`, `alias B.B` resolves to `A.A.A.B.B`, and `alias A.A` resolves to `A.A.A.A`.
      # Shadowed earlier bindings (`D.D`, `A.A.A`, `A.B`) are dropped, and aliases whose leading
      # segment is shadowed by an alias sorted ahead of them get disambiguated with `Elixir.` (#179).
      assert_style(
        """
        alias D.D
        alias B.E
        alias A.{B}
        alias A.{
          A.A,
          B,
          C,
          D
        }
        alias A.B

        alias B.B
        alias A.A
        """,
        """
        alias A.A.A.A
        alias Elixir.A.A.A.B.B
        alias Elixir.A.C
        alias Elixir.A.D
        alias Elixir.B.E
        """
      )
    end

    test "expanding grouped import/require/use does not drop children matching an earlier alias" do
      for {directive, before_alias?} <- [{:import, true}, {:use, true}, {:require, false}] do
        expected =
          if before_alias? do
            """
            defmodule M do
              #{directive} Baz.Bar
              #{directive} Baz.Qux

              alias Foo.Bar
            end
            """
          else
            """
            defmodule M do
              alias Foo.Bar

              #{directive} Baz.Bar
              #{directive} Baz.Qux
            end
            """
          end

        assert_style(
          """
          defmodule M do
            alias Foo.Bar
            #{directive} Baz.{Bar, Qux}
          end
          """,
          expected
        )
      end
    end

    test "hoisting a non-expanded grouped import above an alias does not rewrite its brace children" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style(
        """
        defmodule M do
          alias Foo.Bar
          import Baz.{Bar, Qux}
        end
        """,
        """
        defmodule M do
          import Baz.{Bar, Qux}

          alias Foo.Bar
        end
        """
      )
    end

    test "does not double-expand dependent aliases when an earlier namespace is later shadowed" do
      assert_style(
        """
        defmodule Example do
          alias Alpha.Bravo
          alias Zulu.Alpha
          alias Bravo.Charlie
          alias Charlie.Delta

          def target(), do: Delta
        end
        """,
        """
        defmodule Example do
          alias Alpha.Bravo
          alias Alpha.Bravo.Charlie
          alias Alpha.Bravo.Charlie.Delta
          alias Zulu.Alpha

          def target(), do: Delta
        end
        """
      )
    end

    test "handles indirect self-referential aliases without looping" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style(
        """
        defmodule Example do
          alias Foo
          alias Foo, as: Other
          alias Other.Bar

          def target(), do: Bar
        end
        """,
        """
        defmodule Example do
          alias Foo
          alias Foo, as: Other
          alias Foo.Bar

          def target(), do: Bar
        end
        """
      )
    end

    test "drops shadowed earlier aliases so sorting preserves last-write-wins semantics" do
      assert_style(
        """
        defmodule M do
          alias B.B
          alias A.B
        end
        """,
        """
        defmodule M do
          alias A.B
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias D.D
          alias A.{D}
        end
        """,
        """
        defmodule M do
          alias A.D
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias Z.Foo
          alias Foo.Bar
          alias A.Foo
        end
        """,
        """
        defmodule M do
          alias A.Foo
          alias Z.Foo.Bar
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias Foo.Bar, as: B
          alias Other.B
        end
        """,
        """
        defmodule M do
          alias Other.B
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias A.B
          alias B.B
        end
        """,
        """
        defmodule M do
          alias A.B.B
        end
        """
      )
    end

    test "prunes shadowed multi-alias children when rewrite_multi_alias is false" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style(
        """
        defmodule M do
          alias Z.{Bar, Baz}
          alias A.Bar
        end
        """,
        """
        defmodule M do
          alias A.Bar
          alias Z.Baz
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias A.A
          alias __MODULE__.{A, B}
        end
        """,
        """
        defmodule M do
          alias __MODULE__.{A, B}
        end
        """
      )
    end

    test "disambiguates aliases when as: or warn: false shadows a leading segment after sorting" do
      assert_style(
        """
        defmodule M do
          alias D.F.E
          alias A.B, as: D
        end
        """,
        """
        defmodule M do
          alias A.B, as: D
          alias Elixir.D.F.E
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias B, as: Other
          alias A.B
        end
        """,
        """
        defmodule M do
          alias A.B
          alias Elixir.B, as: Other
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias B.E
          alias A.B, warn: false
        end
        """,
        """
        defmodule M do
          alias A.B, warn: false
          alias Elixir.B.E
        end
        """
      )
    end

    test "reconciles require when a later alias shadows or introduces its leading segment" do
      assert_style(
        """
        defmodule M do
          alias Foo.Bar
          require Bar
          alias Baz.Bar
        end
        """,
        """
        defmodule M do
          alias Baz.Bar

          require Foo.Bar
        end
        """
      )

      # `require Bar, as: MyBar` binds `MyBar`, but the later `alias Other.MyBar` rebinds it. Below the
      # alias block, `as: MyBar` would override `alias Other.MyBar`, so it's dropped.
      assert_style(
        """
        defmodule M do
          alias Foo.Bar
          require Bar, as: MyBar
          alias Baz.Bar
          alias Other.MyBar
        end
        """,
        """
        defmodule M do
          alias Baz.Bar
          alias Other.MyBar

          require Foo.Bar
        end
        """
      )

      assert_style(
        """
        defmodule M do
          require Bar
          alias Foo.Bar
        end
        """,
        """
        defmodule M do
          alias Foo.Bar

          require Elixir.Bar
        end
        """
      )

      # Unshadowed require keeps the short alias name
      assert_style("""
      defmodule M do
        alias Foo.Bar

        require Bar
      end
      """)
    end

    test "expands chained self-referential aliases accurately" do
      assert_style(
        """
        defmodule M do
          alias B.B
          alias B.C
          alias Z.B
        end
        """,
        """
        defmodule M do
          alias B.B.C
          alias Z.B
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias B.B
          alias B.C
          alias A.B
        end
        """,
        """
        defmodule M do
          alias A.B
          alias Elixir.B.B.C
        end
        """
      )

      assert_style(
        """
        defmodule M do
          alias B.B
          alias B.C
        end
        """,
        """
        defmodule M do
          alias B.B
          alias Elixir.B.B.C
        end
        """
      )
    end

    test "expands an alias whose leading segment is already aliased to that same path" do
      # After `alias A.A`, `A` means `A.A`, so `A.A` means `A.A.A`
      assert_style(
        """
        alias A.A
        alias A.A
        """,
        """
        alias A.A.A
        """
      )

      assert_style(
        """
        alias A.A
        alias A, as: B
        """,
        """
        alias A.A
        alias Elixir.A.A, as: B
        """
      )

      assert_style(
        """
        alias A.C, as: A
        alias A.C
        """,
        """
        alias A.C, as: A
        alias Elixir.A.C.C
        """
      )

      assert_style(
        """
        alias A.A
        alias A.A.{C.A, C.C}
        alias C.B.B
        """,
        """
        alias A.A.A.C.A
        alias Elixir.A.A.A.C.C
        alias Elixir.A.A.A.C.C.B.B
        """
      )
    end

    test "drops a brace child shadowed by a later child before sorting when rewrite_multi_alias is false" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      # `Bar.Baz` and `Baz` both bind `Baz`; the later child wins
      assert_style(
        """
        alias Foo.{Bar.Baz, Baz, Qux}
        """,
        """
        alias Foo.{Baz, Qux}
        """
      )

      assert_style(
        """
        alias B.C
        alias C.{B.A, A}
        """,
        """
        alias B.C
        alias B.C.A
        """
      )
    end

    test "tracks the alias set up by require as:" do
      # `require B, as: C` makes `C` mean `B`, so the later `alias C.B` means `alias B.B`
      assert_style(
        """
        require B, as: C
        alias C.B
        """,
        """
        alias B.B

        require Elixir.B, as: C
        """
      )

      assert_style(
        """
        require Foo.Bar, as: Q
        alias Q.Baz
        """,
        """
        alias Foo.Bar.Baz

        require Foo.Bar, as: Q
        """
      )

      # A later alias rebinds the name, so `as:` is dropped rather than left to override it
      assert_style(
        """
        require Foo.Bar, as: Bar
        alias Baz.Bar
        """,
        """
        alias Baz.Bar

        require Foo.Bar
        """
      )

      assert_style(
        """
        require C, as: B
        alias A.C
        alias B.B.A, as: B
        """,
        """
        alias A.C
        alias Elixir.C.B.A, as: B

        require Elixir.C
        """
      )

      # Requires are sorted, so a path through a `require ..., as:` name is expanded
      assert_style(
        """
        require X, as: Y
        require Y.Z
        """,
        """
        require X, as: Y
        require X.Z
        """
      )
    end

    test "resolves aliases and requires through __MODULE__-relative aliases" do
      assert_style(
        """
        defmodule MyApp.Accounts do
          alias __MODULE__.Schemas
          alias Schemas.User
          alias Other.Schemas
        end
        """,
        """
        defmodule MyApp.Accounts do
          alias __MODULE__.Schemas.User
          alias Other.Schemas
        end
        """
      )

      assert_style(
        """
        defmodule MyApp.Accounts do
          alias __MODULE__.{Repo, Schemas}
          require Schemas.User
          alias Other.Schemas
        end
        """,
        """
        defmodule MyApp.Accounts do
          alias __MODULE__.Repo
          alias Other.Schemas

          require __MODULE__.Schemas.User
        end
        """
      )
    end

    test "sorts brace children under a __MODULE__-relative namespace when not expanded" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style(
        """
        defmodule M do
          alias __MODULE__.Schemas.{User, Post}
        end
        """,
        """
        defmodule M do
          alias __MODULE__.Schemas.{Post, User}
        end
        """
      )
    end

    test "doesn't add an Elixir. prefix to an alias that sorts ahead of the alias shadowing its first segment" do
      # `alias MyApp.Models.Money` makes `Money` mean `MyApp.Models.Money` — but only for aliases
      # written *after* it. `Money.Currency` sorts ahead of `MyApp.Models.Money`, so its leading
      # `Money` still refers to the top-level `Money` module and needs no `Elixir.` disambiguation.
      assert_style("""
      alias Money.Currency
      alias MyApp.Models.Money
      """)
    end

    test "expands dependent aliases before sorting (MyProj.Foo then Foo.Bar)" do
      assert_style(
        """
        alias MyProj.Foo
        alias MyProj.ZZyx
        alias Foo.Bar
        alias Bar.Baz
        """,
        """
        alias MyProj.Foo
        alias MyProj.Foo.Bar
        alias MyProj.Foo.Bar.Baz
        alias MyProj.ZZyx
        """
      )
    end

    test "expands __MODULE__" do
      assert_style(
        """
        alias __MODULE__.{B.D, A}
        """,
        """
        alias __MODULE__.A
        alias __MODULE__.B.D
        """
      )
    end

    test "expands use but does not sort it" do
      assert_style(
        """
        use D
        use A
        use A.{
          C,
          B
        }
        import F
        """,
        """
        use D
        use A
        use A.C
        use A.B

        import F
        """
      )
    end

    test "interwoven directives w/o the context of a module" do
      assert_style(
        """
        @type foo :: :ok
        alias D.D
        alias A.{B}
        require A.{
          A,
          C
        }
        alias B.B
        alias A.A
        """,
        """
        alias A.A
        alias D.D
        alias Elixir.A.B.B

        require Elixir.A.A
        require Elixir.A.C

        @type foo :: :ok
        """
      )
    end

    test "respects as" do
      assert_style("""
      alias Foo.Asset
      alias Foo.Project.Loaders, as: ProjectLoaders
      alias Foo.ProjectDevice.Loaders, as: ProjectDeviceLoaders
      alias Foo.User.Loaders
      """)
    end

    test "respects rewrite_multi_alias false" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style("""
      alias A.{B, C}
      """)

      # Multi-aliases are sorted by first child (A.B), so they come before A.D
      assert_style(
        """
        alias A.D
        alias A.{B, E, C}
        """,
        """
        alias A.{B, C, E}
        alias A.D
        """
      )
    end

    test "sorts nested alias/import/require braces when not expanded" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)

      assert_style(
        """
        alias A.{C, B, E}
        require Bar.{B, A}
        import Foo.{Z, A, M}
        """,
        """
        import Foo.{A, M, Z}

        alias A.{B, C, E}

        require Bar.{A, B}
        """
      )

      # `B.A` and `A` both bind `A`, and the later child wins. Sorting would put `B.A` last,
      # so the shadowed `B.A` is dropped before sorting.
      assert_style(
        """
        alias Z.Z
        alias __MODULE__.{C, B.D, B.A, A}
        """,
        """
        alias __MODULE__.{A, B.D, C}
        alias Z.Z
        """
      )
    end
  end

  describe "with comments..." do
    test "moving aliases up through non-directives doesn't move comments up" do
      assert_style(
        """
        defmodule Foo do
          # mdf
          @moduledoc false
          # B
          alias B.B

          # foo
          def foo() do
            # ok
            :ok
          end
          # C
          alias C.C
          # A
          alias A.A
        end
        """,
        """
        defmodule Foo do
          # mdf
          @moduledoc false
          alias A.A
          # B
          alias B.B
          alias C.C

          # foo
          def foo() do
            # ok
            :ok
          end

          # C
          # A
        end
        """
      )
    end
  end

  test "Deletes root level alias" do
    assert_style("alias Foo", "")

    assert_style(
      """
      alias Foo

      Foo.bar()
      """,
      "Foo.bar()"
    )

    assert_style(
      """
      alias unquote(Foo)
      alias Foo
      alias Bar, as: Bop
      alias __MODULE__
      """,
      """
      alias __MODULE__
      alias Bar, as: Bop
      alias unquote(Foo)
      """
    )

    assert_style(
      """
      alias A.A
      alias B.B
      alias C

      require D
      """,
      """
      alias A.A
      alias B.B

      require D
      """
    )
  end

  test "@derive movements" do
    assert_style(
      """
      defmodule F do
        @moduledoc "This is a test"
        defstruct [:a]
        # comment for foo
        def foo, do: :ok
        @derive Inspect
        @derive {Foo, bar: :baz}
      end
      """,
      """
      defmodule F do
        @moduledoc "This is a test"
        @derive Inspect
        @derive {Foo, bar: :baz}
        defstruct [:a]
        # comment for foo
        def foo(), do: :ok
      end
      """
    )

    assert_style "@derive Inspect"
  end

  test "de-aliases use/behaviour/import/moduledoc" do
    assert_style(
      """
      defmodule MyModule do
        alias A.B.C
        @moduledoc "Implements \#{C.foo()}!"
        alias D.F.C
        import C
        alias G.H.C
        @behaviour C
        alias Z.X.C
        use SomeMacro, with: C
        alias A.B, as: D
        import D
      end
      """,
      """
      defmodule MyModule do
        @moduledoc "Implements \#{A.B.C.foo()}!"
        @behaviour G.H.C

        use SomeMacro, with: Z.X.C

        import A.B
        import D.F.C

        alias A.B, as: D
        alias Z.X.C
      end
      """
    )
  end

  describe "module attribute lifting" do
    test "replaces uses in other attributes and `use` correctly" do
      assert_style(
        """
        defmodule MyGreatLibrary do
          @library_options [name: "My Great Library"]
          @moduledoc make_pretty_docs(@library_options)
          use OptionsMagic, my_opts: @library_options
        end
        """,
        """
        library_options = [name: "My Great Library"]

        defmodule MyGreatLibrary do
          @moduledoc make_pretty_docs(library_options)
          use OptionsMagic, my_opts: unquote(library_options)

          @library_options library_options
        end
        """
      )
    end

    test "works with `quote`" do
      assert_style(
        """
        quote do
          @library_options [name: "My Great Library"]
          @moduledoc make_pretty_docs(@library_options)
          use OptionsMagic, my_opts: @library_options
        end
        """,
        """
        library_options = [name: "My Great Library"]

        quote do
          @moduledoc make_pretty_docs(unquote(library_options))
          use OptionsMagic, my_opts: unquote(library_options)

          @library_options unquote(library_options)
        end
        """
      )
    end

    test "unquotes the lifted variable when reassigning the attribute inside `quote`" do
      assert_style(
        """
        defmacro __using__(_opts) do
          quote do
            @max_attempts 1

            use Oban.Pro.Worker, max_attempts: @max_attempts

            def max_attempts(_job), do: @max_attempts
          end
        end
        """,
        """
        defmacro __using__(_opts) do
          max_attempts = 1

          quote do
            use Oban.Pro.Worker, max_attempts: unquote(max_attempts)

            @max_attempts unquote(max_attempts)

            def max_attempts(_job), do: @max_attempts
          end
        end
        """
      )
    end

    test "removes `unquote` from a value lifted out of `quote`" do
      assert_style(
        """
        defmacro __using__(opts) do
          quote do
            @max_attempts unquote(opts)

            use Oban.Pro.Worker, max_attempts: @max_attempts
          end
        end
        """,
        """
        defmacro __using__(opts) do
          max_attempts = opts

          quote do
            use Oban.Pro.Worker, max_attempts: unquote(max_attempts)

            @max_attempts unquote(max_attempts)
          end
        end
        """
      )
    end

    test "doesn't lift code around an `unquote` out of `quote`" do
      assert_style("""
      defmacro __using__(opts) do
        quote do
          @max_attempts unquote(opts)[:max_attempts]

          use Oban.Pro.Worker, max_attempts: @max_attempts
        end
      end
      """)
    end

    test "doesn't lift out of `quote` when `unquote` is disabled" do
      for opts <- ["bind_quoted: [opts: opts]", "unquote: false", "bind_quoted: [opts: opts], unquote: false", "opts"] do
        assert_style("""
        defmacro __using__(opts) do
          quote #{opts} do
            @max_attempts 1

            use Oban.Pro.Worker, max_attempts: @max_attempts
          end
        end
        """)
      end

      assert_style("""
      defmacro __using__(opts) do
        quote bind_quoted: [opts: opts],
              do:
                (
                  @max_attempts 1
                  use Oban.Pro.Worker, max_attempts: @max_attempts
                )
      end
      """)
    end

    test "lifts out of `quote` when `unquote` is explicitly enabled" do
      assert_style(
        """
        defmacro __using__(opts) do
          quote bind_quoted: [opts: opts], unquote: true do
            @max_attempts 1

            use Oban.Pro.Worker, max_attempts: @max_attempts
          end
        end
        """,
        """
        defmacro __using__(opts) do
          max_attempts = 1

          quote bind_quoted: [opts: opts], unquote: true do
            use Oban.Pro.Worker, max_attempts: unquote(max_attempts)

            @max_attempts unquote(max_attempts)
          end
        end
        """
      )
    end

    test "doesn't lift a value with `unquote_splicing` out of `quote`" do
      assert_style("""
      defmacro __using__(opts) do
        quote do
          @queues [:default, unquote_splicing(opts)]

          use Oban.Pro.Worker, queues: @queues
        end
      end
      """)
    end

    test "doesn't lift into a variable that's already in use" do
      assert_style("""
      defmacro __using__(opts) do
        quote do
          @opts unquote(opts)

          use Oban.Pro.Worker, opts: @opts

          def all_opts(), do: unquote(opts)
        end
      end
      """)

      assert_style("""
      defmacro __using__(_opts) do
        max_attempts = 3

        quote do
          @max_attempts 1

          use Oban.Pro.Worker, max_attempts: @max_attempts

          def default_max_attempts(), do: unquote(max_attempts)
        end
      end
      """)

      assert_style("""
      defmodule MyWorker do
        max_attempts = 3
        @max_attempts max_attempts

        use Oban.Pro.Worker, max_attempts: @max_attempts
      end
      """)
    end

    test "doesn't lift a value that depends on where it's evaluated" do
      for value <- [
            "__MODULE__",
            "__ENV__.file",
            "Path.join(__DIR__, \"x\")",
            "some_var",
            "@other + 1",
            "helper()",
            "binding()",
            "Application.compile_env(:app, :key)",
            "%{a: 1}",
            "{1, 2, 3}",
            "~r/x/"
          ] do
        assert_style("""
        defmacro __using__(_opts) do
          quote do
            @value #{value}

            use Foo, value: @value
          end
        end
        """)

        assert_style("""
        defmodule MyModule do
          @value #{value}

          use Foo, value: @value
        end
        """)
      end
    end

    test "doesn't lift an attribute that's set more than once" do
      assert_style("""
      defmodule MyModule do
        @value 1
        use Foo, value: @value
        @value 2
        def value(), do: @value
      end
      """)

      assert_style("""
      defmodule MyModule do
        @value 1
        @value 2

        use Foo, value: @value
      end
      """)
    end

    test "lifts an attribute that shares its name with a function" do
      assert_style(
        """
        defmodule MyModule do
          @value 1
          use Foo, value: @value
          def value, do: @value
        end
        """,
        """
        value = 1

        defmodule MyModule do
          use Foo, value: unquote(value)

          @value value
          def value(), do: @value
        end
        """
      )
    end

    test "doesn't lift an attribute read by a directive other than `use` outside `quote`" do
      assert_style("""
      defmodule MyModule do
        @only [foo: 1]
        import Bar, only: @only
      end
      """)
    end

    test "doesn't lift an alias that resolves relative to the module" do
      assert_style("""
      defmodule A do
        defmodule B do
        end

        @value B

        use Foo, value: @value
      end
      """)

      assert_style("""
      defmodule MyModule do
        alias __MODULE__.Child

        @value Child

        use Foo, value: @value
      end
      """)
    end

    test "resolves aliases in a lifted value" do
      assert_style(
        """
        defmodule MyModule do
          alias My.Repo
          @repo Repo
          use Foo, repo: @repo
        end
        """,
        """
        repo = My.Repo

        defmodule MyModule do
          use Foo, repo: unquote(repo)

          alias My.Repo

          @repo repo
        end
        """
      )

      assert_style(
        """
        defmacro __using__(_opts) do
          quote do
            alias My.Repo
            @repo Repo
            use Foo, repo: @repo
          end
        end
        """,
        """
        defmacro __using__(_opts) do
          repo = My.Repo

          quote do
            use Foo, repo: unquote(repo)

            alias My.Repo

            @repo unquote(repo)
          end
        end
        """
      )
    end
  end

  describe "Credo.Check.Readability.AliasOrder compatibility" do
    test "sorts multi-aliases by first child's full path (alpha)" do
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule Foo do
          alias Enaia.Comments.{Comment, Commentable}
          alias Enaia.CRE.Commentable.CommonImpl
          alias Enaia.CRE.{Account, Deal}
          alias Enaia.Repo
        end
        """,
        """
        defmodule Foo do
          alias Enaia.Comments.Comment
          alias Enaia.Comments.Commentable
          alias Enaia.CRE.Account
          alias Enaia.CRE.Commentable.CommonImpl
          alias Enaia.CRE.Deal
          alias Enaia.Repo
        end
        """
      )
    end

    test "sorts multi-aliases by first child's full path (ascii)" do
      stub(Quokka.Config, :sort_order, fn -> :ascii end)

      assert_style(
        """
        defmodule Foo do
          alias Enaia.Comments.{Comment, Commentable}
          alias Enaia.CRE.{Account, Deal}
          alias Enaia.Repo
        end
        """,
        """
        defmodule Foo do
          alias Enaia.CRE.Account
          alias Enaia.CRE.Deal
          alias Enaia.Comments.Comment
          alias Enaia.Comments.Commentable
          alias Enaia.Repo
        end
        """
      )
    end

    test "parent vs child ordering" do
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule Foo do
          alias Enaia.Comments
          alias Enaia.Comments.{Comment, Commentable}
        end
        """,
        """
        defmodule Foo do
          alias Enaia.Comments
          alias Enaia.Comments.Comment
          alias Enaia.Comments.Commentable
        end
        """
      )
    end

    test "multi-alias vs single alias with deeper nesting" do
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule Foo do
          alias MyApp.B.{A, D}
          alias MyApp.A.B.C
        end
        """,
        """
        defmodule Foo do
          alias MyApp.A.B.C
          alias MyApp.B.A
          alias MyApp.B.D
        end
        """
      )
    end

    test "__MODULE__ multi-alias sorting" do
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule Foo do
          alias __MODULE__.{Z, A, M}
          alias __MODULE__.B
        end
        """,
        """
        defmodule Foo do
          alias __MODULE__.A
          alias __MODULE__.B
          alias __MODULE__.M
          alias __MODULE__.Z
        end
        """
      )
    end

    test "complex real-world scenario" do
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule MyApp.CRE.Commentable do
          alias MyApp.Comments.{Comment, Commentable}
          alias MyApp.CRE.Commentable.CommonImpl
          alias MyApp.CRE.{Account, Deal}
          alias MyApp.Repo
        end
        """,
        """
        defmodule MyApp.CRE.Commentable do
          alias MyApp.Comments.Comment
          alias MyApp.Comments.Commentable
          alias MyApp.CRE.Account
          alias MyApp.CRE.Commentable.CommonImpl
          alias MyApp.CRE.Deal
          alias MyApp.Repo
        end
        """
      )
    end

    test "multi-alias first child sorts before single alias (keeps multi-alias)" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule Foo do
          alias Foo.B
          alias Foo.AAA.{X, Y}
        end
        """,
        """
        defmodule Foo do
          alias Foo.AAA.{X, Y}
          alias Foo.B
        end
        """
      )
    end

    test "keeps multi-alias when single alias shares sort key" do
      stub(Quokka.Config, :rewrite_multi_alias?, fn -> false end)
      stub(Quokka.Config, :sort_order, fn -> :alpha end)

      assert_style(
        """
        defmodule Foo do
          alias Foo.{Bar, Baz}
          alias Foo.Bar
        end
        """,
        """
        defmodule Foo do
          alias Foo.Bar
          alias Foo.{Bar, Baz}
        end
        """
      )
    end
  end
end
