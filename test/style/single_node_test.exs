# Copyright 2024 Adobe. All rights reserved.
# Copyright 2025 SmartRent. All rights reserved.
# This file is licensed to you under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License. You may obtain a copy
# of the License at http://www.apache.org/licenses/LICENSE-2.0

# Unless required by applicable law or agreed to in writing, software distributed under
# the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR REPRESENTATIONS
# OF ANY KIND, either express or implied. See the License for the specific language
# governing permissions and limitations under the License.

defmodule Quokka.Style.SingleNodeTest do
  use Quokka.StyleCase, async: true
  use Mimic

  setup do
    stub(Quokka.Config, :zero_arity_parens?, fn -> true end)

    :ok
  end

  test "string sigil rewrites" do
    assert_style ~s|""|
    assert_style ~s|"\\""|
    assert_style ~s|"\\"\\""|
    assert_style ~s|"\\"\\"\\""|
    assert_style ~s|"\\"\\"\\"\\""|, ~s|~s("""")|

    # choose closing delimiter wisely, based on what has the least conflicts, in the styliest order
    assert_style ~s/"\\"\\"\\"\\" )"/, ~s/~s{"""" )}/
    assert_style ~s/"\\"\\"\\"\\" })"/, ~s/~s|"""" })|/
    assert_style ~s/"\\"\\"\\"\\" |})"/, ~s/~s["""" |})]/
    assert_style ~s/"\\"\\"\\"\\" ]|})"/, ~s/~s'"""" ]|})'/
    assert_style ~s/"\\"\\"\\"\\" ']|})"/, ~s/~s<"""" ']|})>/
    assert_style ~s/"\\"\\"\\"\\" >']|})"/, ~s|~s/"""" >']\|})/|
    assert_style ~s/"\\"\\"\\"\\" \/>']|})"/, ~s|~s("""" />']\|}\\))|
  end

  describe "folds non-piped Kernel operators into inline expressions" do
    test "binary operator" do
      assert_style "Kernel./(total, size)", "total / size"
      assert_style "Kernel.++(a, b)", "a ++ b"
      assert_style "Kernel.<>(a, b)", "a <> b"
      assert_style "Kernel.in(a, b)", "a in b"
      assert_style "Kernel.and(a, b)", "a and b"
    end

    test "every binary Kernel operator" do
      for op <- [
            "++",
            "--",
            "&&",
            "||",
            "in",
            "-",
            "*",
            "+",
            "/",
            ">",
            "<",
            "<=",
            ">=",
            "==",
            "and",
            "or",
            "!=",
            "!==",
            "===",
            "<>"
          ] do
        assert_style "Kernel.#{op}(a, b)", "a #{op} b"
      end
    end

    test "unary operator" do
      assert_style "Kernel.-(x)", "-x"
      assert_style "Kernel.+(x)", "+x"
      assert_style "Kernel.!(x)", "!x"
      assert_style "Kernel.not(x)", "not x"
    end

    test "folds when nested in other expressions" do
      assert_style "foo(Kernel./(a, b))", "foo(a / b)"
      assert_style "x = Kernel.*(a, b)", "x = a * b"
      assert_style "Kernel./(a, b) + c", "a / b + c"
    end

    test "preserves operator precedence with parens" do
      # `*` binds tighter than `+`, so the folded subtraction needs parens to keep its meaning
      assert_style "Kernel.*(Kernel.-(a, b), c)", "(a - b) * c"
    end

    test "lets the Pipes style own piped Kernel operators" do
      assert_style "a |> b() |> Kernel.++(c)", "b(a) ++ c"
      assert_style "a |> b() |> Kernel.-(c)", "b(a) - c"

      # A non-terminal operator in a longer chain is still left alone.
      assert_style "a |> b() |> Kernel.++(c) |> d()"
    end
  end

  describe "{Keyword/Map}.merge/2 of a single key => *.put/3" do
    test "in a pipe" do
      for module <- ["Map", "Keyword"] do
        assert_style(
          "foo |> #{module}.merge(%{one_key: :bar}) |> bop()",
          "foo |> #{module}.put(:one_key, :bar) |> bop()"
        )
      end
    end

    test "normal call" do
      for module <- ["Map", "Keyword"] do
        assert_style(
          "#{module}.merge(foo, %{one_key: :bar})",
          "#{module}.put(foo, :one_key, :bar)"
        )

        assert_style("#{module}.merge(foo, one_key: :bar)", "#{module}.put(foo, :one_key, :bar)")
        # # doesn't rewrite if there's a custom merge strategy
        assert_style("#{module}.merge(foo, %{one_key: :bar}, custom_merge_strategy)")
        # # doesn't rewrite if > 1 key
        assert_style("#{module}.merge(foo, %{a: :b, c: :d})")
      end
    end
  end

  test "{Map/Keyword}.drop with a single key" do
    for module <- ["Map", "Keyword"] do
      for singular <- [":key", "key", "%{}", "[]", "1", "\"key\""] do
        assert_style("#{module}.drop(foo, [#{singular}])", "#{module}.delete(foo, #{singular})")

        assert_style(
          "foo |> #{module}.drop([#{singular}]) |> bar()",
          "foo |> #{module}.delete(#{singular}) |> bar()"
        )
      end

      assert "#{module}.drop(foo, [])"
      assert "foo |> #{module}.drop([]) |> bar()"

      for plurality <- ["[]", "[a, b]", "[a | b]", "some_list"] do
        assert_style("#{module}.drop(foo, #{plurality})")
        assert_style("foo |> #{module}.drop(#{plurality}) |> bar()")
      end
    end
  end

  describe "checking empty enums" do
    test "Enum.count(enum, fn) == 0 => not Enum.any?(enum, fn)" do
      assert_style("Enum.count(foo, &my_fn/1) == 0", "not Enum.any?(foo, &my_fn/1)")
      assert_style("0 == Enum.count(foo, &my_fn/1)", "not Enum.any?(foo, &my_fn/1)")
      assert_style("foo |> bar() |> Enum.count(fn v -> length(v) end) == 0")
      assert_style("0 == foo |> bar() |> Enum.count(&my_fn/1)")
    end

    test "Enum.count(enum, fn) > 0 => Enum.any?(enum, fn)" do
      assert_style("Enum.count(foo, &my_fn/1) > 0", "Enum.any?(foo, &my_fn/1)")
      assert_style("0 < Enum.count(foo, &my_fn/1)", "Enum.any?(foo, &my_fn/1)")
      assert_style("Enum.count(foo, fn v -> length(v) end) > 0", "Enum.any?(foo, fn v -> length(v) end)")

      assert_style(
        "foo |> bar() |> Enum.count(fn v -> length(v) end) > 0",
        "foo |> bar() |> Enum.any?(fn v -> length(v) end)"
      )

      assert_style("0 < foo |> bar() |> Enum.count(&my_fn/1)", "foo |> bar() |> Enum.any?(&my_fn/1)")
    end

    test "Enum.count(enum, fn) != 0 => Enum.any?(enum, fn)" do
      assert_style("Enum.count(foo, &my_fn/1) != 0", "Enum.any?(foo, &my_fn/1)")

      assert_style(
        "foo |> bar() |> Enum.count(fn v -> length(v) end) != 0",
        "foo |> bar() |> Enum.any?(fn v -> length(v) end)"
      )

      assert_style("0 != foo |> bar() |> Enum.count(&my_fn/1)", "foo |> bar() |> Enum.any?(&my_fn/1)")
    end

    test "length(enum) == 0 => Enum.empty?(enum)" do
      assert_style("length(foo) == 0", "Enum.empty?(foo)")
      assert_style("0 == length(foo)", "Enum.empty?(foo)")
      assert_style("foo |> bar() |> length() === 0", "foo |> bar() |> Enum.empty?()")
      assert_style("0 == foo |> bar() |> length()", "foo |> bar() |> Enum.empty?()")
    end

    test "Enum.count(enum) == 0 => Enum.empty?(enum)" do
      assert_style("Enum.count(foo) == 0", "Enum.empty?(foo)")
      assert_style("0 == Enum.count(foo)", "Enum.empty?(foo)")
      assert_style("foo |> bar() |> Enum.count() === 0", "foo |> bar() |> Enum.empty?()")
      assert_style("0 == foo |> bar() |> Enum.count()", "foo |> bar() |> Enum.empty?()")
    end

    test "length(enum) > 0 => not Enum.empty?(enum)" do
      assert_style("length(foo) > 0", "not Enum.empty?(foo)")
      assert_style("0 < length(foo)", "not Enum.empty?(foo)")
    end

    test "length(enum) != 0 => not Enum.empty?(enum)" do
      assert_style("length(foo) != 0", "not Enum.empty?(foo)")
      assert_style("0 != length(foo)", "not Enum.empty?(foo)")
    end

    test "Enum.count(enum) > 0 => not Enum.empty?(enum)" do
      assert_style("Enum.count(foo) > 0", "not Enum.empty?(foo)")
      assert_style("0 < Enum.count(foo)", "not Enum.empty?(foo)")
    end

    test "Enum.count(enum) != 0 => not Enum.empty?(enum)" do
      assert_style("Enum.count(foo) != 0", "not Enum.empty?(foo)")
      assert_style("0 != Enum.count(foo)", "not Enum.empty?(foo)")
    end

    test "does not monkey with other variants of length or count functions" do
      assert_style("MyModule.length(foo) == 0", "MyModule.length(foo) == 0")
      assert_style("MyModule.Enum.count(foo) == 0", "MyModule.Enum.count(foo) == 0")
      assert_style("MyModule.Enum.count(foo, &my_fn/1) == 0", "MyModule.Enum.count(foo, &my_fn/1) == 0")
    end

    test "rewrites length in guards to guard-friendly expressions" do
      assert_style(
        """
        defmodule MyModule do
          def foo(bar) when length(bar) == 0 do
            :ok
          end

          defmodule Nested do
            def baz(bop) when length(bop) > 0 do
              :ok
            end
          end
        end
        """,
        """
        defmodule MyModule do
          def foo(bar) when bar == [] do
            :ok
          end

          defmodule Nested do
            def baz(bop) when is_list(bop) and bop != [] do
              :ok
            end
          end
        end
        """
      )

      # Function guards with length
      assert_style(
        """
        def foo(list) when length(list) > 0 do
          :ok
        end
        """,
        """
        def foo(list) when is_list(list) and list != [] do
          :ok
        end
        """
      )

      assert_style(
        """
        defp bar(items) when is_list(items) and length(items) > 0 do
          :ok
        end
        """,
        """
        defp bar(items) when is_list(items) and items != [] do
          :ok
        end
        """
      )

      # Function guards with Enum.count
      assert_style("""
      def baz(enum) when Enum.count(enum) > 0 do
        :not_empty
      end
      """)

      # Case statement guards
      assert_style(
        """
        case list do
          items when length(items) > 0 -> :has_items
          _ -> :empty
        end
        """,
        """
        case list do
          items when is_list(items) and items != [] -> :has_items
          _ -> :empty
        end
        """
      )

      # Multiple guard conditions
      assert_style(
        """
        def process(data) when is_list(data) and length(data) == 0 do
          :empty_list
        end
        """,
        """
        def process(data) when is_list(data) and data == [] do
          :empty_list
        end
        """
      )

      # Guards with < operator
      assert_style(
        """
        def validate(items) when 0 < length(items) do
          :valid
        end
        """,
        """
        def validate(items) when is_list(items) and [] != items do
          :valid
        end
        """
      )

      # Test length(enum) != 0 in guards
      assert_style(
        """
        def process(data) when length(data) != 0 do
          :non_empty
        end
        """,
        """
        def process(data) when is_list(data) and data != [] do
          :non_empty
        end
        """
      )

      # Test 0 != length(enum) in guards
      assert_style(
        """
        def process(data) when 0 != length(data) do
          :non_empty
        end
        """,
        """
        def process(data) when is_list(data) and [] != data do
          :non_empty
        end
        """
      )

      # Test 0 == length(enum) in guards
      assert_style(
        """
        def process(data) when 0 == length(data) do
          :empty
        end
        """,
        """
        def process(data) when [] == data do
          :empty
        end
        """
      )

      # Test is_list with != 0 - should optimize
      assert_style(
        """
        def process(data) when is_list(data) and length(data) != 0 do
          :non_empty
        end
        """,
        """
        def process(data) when is_list(data) and data != [] do
          :non_empty
        end
        """
      )

      # Test is_list with == 0 - should optimize  
      assert_style(
        """
        def process(data) when is_list(data) and 0 == length(data) do
          :empty
        end
        """,
        """
        def process(data) when is_list(data) and [] == data do
          :empty
        end
        """
      )
    end

    test "rewrites length/count checks outside guard clauses" do
      # Normal function bodies should still be rewritten
      assert_style(
        """
        defmodule MyModule do
          def foo(list) when length(list) > 0 do
            perform_side_effect(list)

            if length(list) > 0 do
              :ok
            end
          end

          def baz(bop) when is_list(bop) do
            if Enum.count(bop) == 0 or length(bop) == 0 do
              :ok
            end
          end

          def whiz(a, b, c, d, e) when (length(a) > 0 and is_list(b)) or (is_list(c) and length(c) > 0) or (is_map(d) and length(e) == 3) do
            if length(bop) > 0 do
              :ok
            end
          end

          defmodule Nested do
            def bar(list) when length(list) == 0 do
              if length(list) == 0 do
                :ok
              end
            end
          end
        end
        """,
        """
        defmodule MyModule do
          def foo(list) when is_list(list) and list != [] do
            perform_side_effect(list)

            if not Enum.empty?(list) do
              :ok
            end
          end

          def baz(bop) when is_list(bop) do
            if Enum.empty?(bop) or Enum.empty?(bop) do
              :ok
            end
          end

          def whiz(a, b, c, d, e)
              when (is_list(a) and a != [] and is_list(b)) or (is_list(c) and c != []) or (is_map(d) and length(e) == 3) do
            if not Enum.empty?(bop) do
              :ok
            end
          end

          defmodule Nested do
            def bar(list) when list == [] do
              if Enum.empty?(list) do
                :ok
              end
            end
          end
        end
        """
      )

      # Case expressions (not guards) should be rewritten
      assert_style(
        """
        case length(items) > 0 do
          true -> :has_items
          false -> :empty
        end
        """,
        """
        case not Enum.empty?(items) do
          true -> :has_items
          false -> :empty
        end
        """
      )
    end
  end

  describe "Timex.now/0,1" do
    test "Timex.now/0 => DateTime.utc_now/0" do
      assert_style("Timex.now()", "DateTime.utc_now()")
      assert_style("Timex.now() |> foo() |> bar()", "DateTime.utc_now() |> foo() |> bar()")
    end

    test "leaves Timex.now/1 alone" do
      assert_style("Timex.now(tz)", "Timex.now(tz)")

      assert_style(
        """
        timezone
        |> Timex.now()
        |> foo()
        """,
        """
        timezone
        |> Timex.now()
        |> foo()
        """
      )
    end
  end

  describe "Timex.today/0,1" do
    test "Timex.today/0 => Date.utc_today/0" do
      assert_style("Timex.today()", "Date.utc_today()")
      assert_style("Timex.today() |> foo() |> bar()", "Date.utc_today() |> foo() |> bar()")
    end

    test "leaves Timex.today/1 alone" do
      assert_style("Timex.today(tz)", "Timex.today(tz)")

      assert_style(
        """
        timezone
        |> Timex.today()
        |> foo()
        """,
        """
        timezone
        |> Timex.today()
        |> foo()
        """
      )
    end
  end

  test "{DateTime,NaiveDateTime,Time,Date}.compare to {DateTime,NaiveDateTime,Time,Date}.before?" do
    assert_style("DateTime.compare(foo, bar) == :lt", "DateTime.before?(foo, bar)")
    assert_style("NaiveDateTime.compare(foo, bar) == :lt", "NaiveDateTime.before?(foo, bar)")
    assert_style("Time.compare(foo, bar) == :lt", "Time.before?(foo, bar)")
    assert_style("Date.compare(foo, bar) == :lt", "Date.before?(foo, bar)")
  end

  test "{DateTime,NaiveDateTime,Time,Date}.compare to {DateTime,NaiveDateTime,Time,Date}.after?" do
    assert_style("DateTime.compare(foo, bar) == :gt", "DateTime.after?(foo, bar)")
    assert_style("NaiveDateTime.compare(foo, bar) == :gt", "NaiveDateTime.after?(foo, bar)")
    assert_style("Time.compare(foo, bar) == :gt", "Time.after?(foo, bar)")
    assert_style("Time.compare(foo, bar) == :gt", "Time.after?(foo, bar)")
  end

  describe "def / defp" do
    test "0-arity functions have parens added" do
      assert_style("def foo, do: :ok", "def foo(), do: :ok")
      assert_style("defp foo, do: :ok", "defp foo(), do: :ok")

      assert_style(
        """
        def foo do
        :ok
        end
        """,
        """
        def foo() do
          :ok
        end
        """
      )

      assert_style(
        """
        defp foo do
        :ok
        end
        """,
        """
        defp foo() do
          :ok
        end
        """
      )

      # Regression: be wary of invocations with extra parens from metaprogramming
      assert_style("def metaprogramming(foo)(), do: bar")
    end

    test "0-arity functions have parens removed when Quokka.Config.zero_arity_parens? is false" do
      stub(Quokka.Config, :zero_arity_parens?, fn -> false end)

      assert_style("def foo(), do: :ok", "def foo, do: :ok")
      assert_style("defp foo(), do: :ok", "defp foo, do: :ok")

      assert_style(
        """
        def foo() do
        :ok
        end
        """,
        """
        def foo do
          :ok
        end
        """
      )

      assert_style(
        """
        defp foo() do
        :ok
        end
        """,
        """
        defp foo do
          :ok
        end
        """
      )

      # Regression: be wary of invocations with extra parens from metaprogramming
      assert_style("def metaprogramming(foo)(), do: bar")
    end

    test "prefers implicit try" do
      for def_style <- ["def", "defp"] do
        assert_style(
          """
          #{def_style} foo() do
            try do
              :ok
            rescue
              exception -> :excepted
            catch
              :a_throw -> :thrown
            else
              i_forgot -> i_forgot.this_could_happen
            after
              :done
            end
          end
          """,
          """
          #{def_style} foo() do
            :ok
          rescue
            exception -> :excepted
          catch
            :a_throw -> :thrown
          else
            i_forgot -> i_forgot.this_could_happen
          after
            :done
          end
          """
        )
      end
    end

    test "doesnt rewrite when there are other things in the body" do
      assert_style("""
      def foo() do
        try do
          :ok
        rescue
          exception -> :excepted
        end

        :after_try
      end
      """)
    end
  end

  describe "RHS pattern matching" do
    test "left arrows" do
      assert_style(
        "with {:ok, result = %{}} <- foo, do: result",
        "with {:ok, %{} = result} <- foo, do: result"
      )

      assert_style("for map = %{} <- maps, do: map[:key]", "for %{} = map <- maps, do: map[:key]")
    end

    test "case statements" do
      assert_style(
        """
        case foo do
          bar = %{baz: baz? = true} -> :baz?
          opts = [[a = %{}] | _] -> a
        end
        """,
        """
        case foo do
          %{baz: true = baz?} = bar -> :baz?
          [[%{} = a] | _] = opts -> a
        end
        """
      )
    end

    test "regression: ignores unquoted cases" do
      assert_style("case foo, do: unquote(quoted)")
    end

    test "removes a double-var assignment when one var is _" do
      assert_style("def foo(_ = bar), do: bar", "def foo(bar), do: bar")
      assert_style("def foo(bar = _), do: bar", "def foo(bar), do: bar")

      assert_style(
        """
        case foo do
          bar = _ -> :ok
        end
        """,
        """
        case foo do
          bar -> :ok
        end
        """
      )

      assert_style(
        """
        case foo do
          _ = bar -> :ok
        end
        """,
        """
        case foo do
          bar -> :ok
        end
        """
      )
    end

    test "defs" do
      assert_style(
        "def foo(bar = %{baz: baz? = true}, opts = [[a = %{}] | _]), do: :ok",
        "def foo(%{baz: true = baz?} = bar, [[%{} = a] | _] = opts), do: :ok"
      )
    end

    test "anonymous functions" do
      assert_style(
        "fn bar = %{baz: baz? = true}, opts = [[a = %{}] | _] -> :ok end",
        "fn %{baz: true = baz?} = bar, [[%{} = a] | _] = opts -> :ok end"
      )
    end

    test "leaves those poor case statements alone!" do
      assert_style("""
      cond do
        foo = Repo.get(Bar, 1) -> foo
        x == y -> :kaboom?
        true -> :else
      end
      """)
    end

    test "with statements" do
      assert_style(
        """
        with ok = :ok <- foo, :ok <- yeehaw() do
          ok
        else
          error = :error -> error
          other -> other
        end
        """,
        """
        with :ok = ok <- foo, :ok <- yeehaw() do
          ok
        else
          :error = error -> error
          other -> other
        end
        """
      )
    end
  end

  describe "numbers" do
    test "styles floats and integers with >4 digits" do
      stub(Quokka.Config, :large_numbers_gt, fn -> 9999 end)
      assert_style("10000", "10_000")
      assert_style("1_0_0_0_0", "10_000")
      assert_style("-543213", "-543_213")
      assert_style("123456789", "123_456_789")
      assert_style("55333.22", "55_333.22")
      assert_style("-123456728.0001", "-123_456_728.0001")
    end

    test "stays away from small numbers, strings and science" do
      assert_style("1234")
      assert_style("9999")
      assert_style(~s|"10000"|)
      assert_style("0xFFFF")
      assert_style("0x123456")
      assert_style("0b1111_1111_1111_1111")
      assert_style("0o777_7777")
    end

    test "respects quokka config exclude: :nums_with_underscores" do
      stub(Quokka.Config, :exclude_nums_with_underscores?, fn -> true end)
      assert_style("100_00", "100_00")
      assert_style("1_0_0_0_0", "1_0_0_0_0")

      stub(Quokka.Config, :exclude_nums_with_underscores?, fn -> false end)
      assert_style("100_00", "10_000")
      assert_style("1_0_0_0_0", "10_000")
    end

    test "respects credo config :only_greater_than" do
      stub(Quokka.Config, :large_numbers_gt, fn -> 20_000 end)
      assert_style("20000", "20000")
      assert_style("20001", "20_001")
    end

    test "respects credo config LargeNumbers false" do
      stub(Quokka.Config, :large_numbers_gt, fn -> :infinity end)
      assert_style("10000", "10000")
    end
  end

  describe "nested Enum.map in $collectable.new" do
    test "respects inefficient_functions config" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)

      for enum <- ["Enum", "Stream"] do
        assert_style("Enum.into(#{enum}.map(items, mapper), %{})")

        for collectable <- ["Map", "Keyword", "MapSet"] do
          assert_style("#{collectable}.new(#{enum}.map(items, mapper))")
          assert_style("Enum.into(#{enum}.map(items, mapper), #{collectable}.new())")
        end
      end
    end

    test "folds the mapper into the collectable constructor" do
      for collectable <- ["Map", "Keyword", "MapSet"], enum <- ["Enum", "Stream"] do
        assert_style("#{collectable}.new(#{enum}.map(items, mapper))", "#{collectable}.new(items, mapper)")
      end
    end

    test "folds Enum.into and its nested mapper in one pass" do
      for enum <- ["Enum", "Stream"] do
        assert_style("Enum.into(#{enum}.map(items, mapper), %{})", "Map.new(items, mapper)")

        for collectable <- ["Map", "Keyword", "MapSet"] do
          assert_style(
            "Enum.into(#{enum}.map(items, mapper), #{collectable}.new())",
            "#{collectable}.new(items, mapper)"
          )
        end
      end
    end

    test "preserves comments before the nested mapper" do
      for collectable <- ["Map", "Keyword", "MapSet"], enum <- ["Enum", "Stream"] do
        assert_style(
          """
          #{collectable}.new(
            # index by id
            #{enum}.map(users, &{&1.id, &1})
          )
          """,
          """
          #{collectable}.new(
            # index by id
            users,
            &{&1.id, &1}
          )
          """
        )
      end
    end

    test "multiline anonymous mapper" do
      assert_style(
        """
        Map.new(
          Enum.map(owner_emails, fn job ->
            email = decode_email(job)
            {List.first(email.to), email}
          end)
        )
        """,
        """
        Map.new(owner_emails, fn job ->
          email = decode_email(job)
          {List.first(email.to), email}
        end)
        """
      )
    end

    test "leaves other shapes alone" do
      assert_style("Map.new(Enum.map(items, mapper), other)")
      assert_style("Map.new(Enum.filter(items, filterer))")
      assert_style("Map.new(Foo.map(items, mapper))")
    end
  end

  describe "Enum.into and $collectable.new" do
    test "into an empty map" do
      assert_style("Enum.into(a, %{})", "Map.new(a)")
      assert_style("Enum.into(a, %{}, mapper)", "Map.new(a, mapper)")
    end

    test "into a list" do
      assert_style("Enum.into(a, [])", "Enum.to_list(a)")
      assert_style("Enum.into(a, [], mapper)", "Enum.map(a, mapper)")
      assert_style("a |> Enum.into([]) |> bar()", "a |> Enum.to_list() |> bar()")
      assert_style("a |> Enum.into([], mapper) |> bar()", "a |> Enum.map(mapper) |> bar()")
    end

    test "into a collectable" do
      assert_style("Enum.into(a, foo)")
      assert_style("Enum.into(a, foo, mapper)")

      for collectable <- ~W(Map Keyword MapSet), new = "#{collectable}.new" do
        assert_style("Enum.into(a, #{new})", "#{new}(a)")
        assert_style("Enum.into(a, #{new}, mapper)", "#{new}(a, mapper)")
      end
    end
  end

  describe "Enum.reverse/1 and ++" do
    test "optimizes into `Enum.reverse/2`" do
      assert_style("Enum.reverse(foo) ++ bar", "Enum.reverse(foo, bar)")
      assert_style("Enum.reverse(foo, bar) ++ bar")
    end
  end

  describe "to_timeout" do
    test "to next unit" do
      facts = [
        {1000, :millisecond, :second},
        {60, :second, :minute},
        {60, :minute, :hour},
        {24, :hour, :day},
        {7, :day, :week}
      ]

      for {n, unit, next} <- facts do
        assert_style "to_timeout(#{unit}: #{n} * m)", "to_timeout(#{next}: m)"
        assert_style "to_timeout(#{unit}: m * #{n})", "to_timeout(#{next}: m)"
        assert_style "to_timeout(#{unit}: #{n})", "to_timeout(#{next}: 1)"
      end

      assert_style "to_timeout(second: 60 * 60)", "to_timeout(hour: 1)"
    end

    test "doesnt mess with" do
      assert_style "to_timeout(hour: n * m)"
      assert_style "to_timeout(whatever)"
      assert_style "to_timeout(hour: 24 * 1, second: 60 * 4)"
    end
  end

  describe "assert Repo.one/1 rewrites" do
    test "rewrites Repo.one in assertions to Repo.exists?" do
      # Make sure legitimate comparisons are not rewritten
      assert_style("assert Repo.one(query) == %{some: :struct}")
      assert_style("assert %{id: ^my_id} = Repo.one(query)")
      assert_style("assert Repo.one(query) |> Map.get(:my_key)")

      assert_style(
        "assert DB.Repo.one(from(u in User, where: u.active))",
        "assert DB.Repo.exists?(from(u in User, where: u.active))"
      )

      assert_style("assert Repo.one(User)", "assert Repo.exists?(User)")
      assert_style("assert Repo.one(from(User))", "assert Repo.exists?(from(User))")
      assert_style("assert Repo.one(where(User, id: ^id))", "assert Repo.exists?(where(User, id: ^id))")
    end

    # For a query like from(u in User, where: u.id == ^id, select: u.is_admin),
    # Repo.one/1 can return false or nil, while Repo.exists?/1 would return true
    # because the row exists
    test "doesn't rewrite when the query might select a falsey value" do
      assert_style("assert Repo.one(query)")
      assert_style("assert MyApp.Repo.one(query)")
      assert_style("assert MyApp.Repo.one(query, timeout: 5000)")
      assert_style("assert Repo.one(build_query())")
      assert_style("assert Repo.one(from(u in query, where: u.active))")
      assert_style("assert Repo.one(where(query, id: ^id))")
      assert_style("assert Repo.one(from(u in User, where: u.id == ^id, select: u.is_admin))")
      assert_style("assert Repo.one(from(u in User, where: u.id == ^id, select: u))")
      assert_style("assert Repo.one(from(u in User, where: u.id == ^id, select_merge: %{admin: u.is_admin}))")
      assert_style("assert Repo.one(select(User, [u], u.is_admin))")
      assert_style("assert Repo.one(Ecto.Query.select(User, [u], u.is_admin))")
      assert_style("assert Repo.one(query) == false")
      assert_style("assert Repo.one(query) == nil")
    end

    test "preserves arguments and complex queries" do
      assert_style(
        "assert Repo.one(from(u in User, join: p in assoc(u, :posts), where: u.id == ^id, preload: [posts: p]))",
        "assert Repo.exists?(from(u in User, join: p in assoc(u, :posts), where: u.id == ^id, preload: [posts: p]))"
      )

      assert_style(
        "assert MyApp.Repo.one(User, timeout: 5000)",
        "assert MyApp.Repo.exists?(User, timeout: 5000)"
      )
    end

    test "does not rewrite non-Repo modules ending in different names" do
      assert_style("assert User.one(query)")
      assert_style("assert MyModule.one(query)")
      assert_style("assert Enum.one(query)")
    end

    test "does not rewrite non-assert/refute contexts" do
      assert_style("Repo.one(query)")
      assert_style("thing = Repo.one(query)")
      assert_style("%{id: id} = Repo.one(query)")
      assert_style("%{id: ^id} = Repo.one(query)")
      assert_style("%{id: 123} = Repo.one(query)")
    end

    test "handles piped Repo.one calls in assertions" do
      assert_style(
        "assert from(u in User, where: u.active) |> DB.Repo.one(timeout: 5000)",
        "assert from(u in User, where: u.active) |> DB.Repo.exists?(timeout: 5000)"
      )

      # Complex piped expressions
      assert_style(
        "assert User |> where(id: ^id) |> order_by(:inserted_at) |> Repo.one()",
        "assert User |> where(id: ^id) |> order_by(:inserted_at) |> Repo.exists?()"
      )

      assert_style(
        "assert User |> Ecto.Query.where(id: ^id) |> MyApp.Repo.one()",
        "assert User |> Ecto.Query.where(id: ^id) |> MyApp.Repo.exists?()"
      )
    end

    test "doesn't rewrite piped Repo.one calls when the query might select a falsey value" do
      assert_style("assert query |> MyApp.Repo.one()")
      assert_style("assert from(stuff) |> Repo.one()")
      assert_style("assert query |> transform() |> Repo.one()")
      assert_style("assert User |> transform() |> Repo.one()")
      assert_style("assert from(u in User, where: u.id == ^id, select: u.is_admin) |> Repo.one()")
      assert_style("assert User |> where(id: ^id) |> select(:is_admin) |> Repo.one()")
      assert_style("assert User |> where(id: ^id) |> Ecto.Query.select([u], u.is_admin) |> Repo.one()")
    end

    test "rewrites Repo.one in refute statements to Repo.exists?" do
      # Make sure legitimate comparisons are not rewritten
      assert_style("refute Repo.one(query) |> Map.get(:my_key)")

      assert_style(
        "refute DB.Repo.one(from(u in User, where: u.active))",
        "refute DB.Repo.exists?(from(u in User, where: u.active))"
      )

      # Preserves arguments and complex queries
      assert_style(
        "refute Repo.one(from(u in User, where: u.id == ^id, preload: :posts))",
        "refute Repo.exists?(from(u in User, where: u.id == ^id, preload: :posts))"
      )

      assert_style(
        "refute MyApp.Repo.one(User, timeout: 5000)",
        "refute MyApp.Repo.exists?(User, timeout: 5000)"
      )
    end

    test "doesn't rewrite refutes when the query might select a falsey value" do
      assert_style("refute Repo.one(query)")
      assert_style("refute MyApp.Repo.one(query)")
      assert_style("refute MyApp.Repo.one(query, timeout: 5000)")
      assert_style("refute Repo.one(from(u in User, where: u.id == ^id, select: u.is_admin))")
      assert_style("refute Repo.one(query) == false")
      assert_style("refute Repo.one(query) == nil")
    end

    test "handles piped Repo.one calls in refute statements" do
      assert_style(
        "refute from(User) |> Repo.one()",
        "refute from(User) |> Repo.exists?()"
      )

      assert_style(
        "refute from(u in User, where: u.active) |> DB.Repo.one(timeout: 5000)",
        "refute from(u in User, where: u.active) |> DB.Repo.exists?(timeout: 5000)"
      )

      # Complex piped expressions
      assert_style(
        "refute User |> where(id: ^id) |> order_by(:inserted_at) |> Repo.one()",
        "refute User |> where(id: ^id) |> order_by(:inserted_at) |> Repo.exists?()"
      )

      assert_style("refute query |> MyApp.Repo.one()")
      assert_style("refute from(stuff) |> Repo.one()")
      assert_style("refute query |> transform() |> Repo.one()")
      assert_style("refute User |> where(id: ^id) |> select(:is_admin) |> Repo.one()")
    end

    test "does not rewrite non-Repo modules in refute statements" do
      assert_style("refute User.one(query)")
      assert_style("refute MyModule.one(query)")
      assert_style("refute Enum.one(query)")
    end

    test "respects inefficient_functions config" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)
      assert_style("assert Repo.one(from(u in User, where: u.active))")
      assert_style("assert MyApp.Repo.one(from(u in User, where: u.active))")
      assert_style("refute Repo.one(from(u in User, where: u.active))")
      assert_style("refute MyApp.Repo.one(from(u in User, where: u.active))")

      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)

      assert_style(
        "assert Repo.one(from(u in User, where: u.active))",
        "assert Repo.exists?(from(u in User, where: u.active))"
      )

      assert_style(
        "assert MyApp.Repo.one(from(u in User, where: u.active))",
        "assert MyApp.Repo.exists?(from(u in User, where: u.active))"
      )

      assert_style(
        "refute Repo.one(from(u in User, where: u.active))",
        "refute Repo.exists?(from(u in User, where: u.active))"
      )

      assert_style(
        "refute MyApp.Repo.one(from(u in User, where: u.active))",
        "refute MyApp.Repo.exists?(from(u in User, where: u.active))"
      )
    end
  end

  describe "conditional Repo.one/1 rewrites" do
    test "rewrites Repo.one in if statements" do
      assert_style(
        """
        if Repo.one(User) do
          :ok
        end
        """,
        """
        if Repo.exists?(User) do
          :ok
        end
        """
      )

      assert_style(
        """
        if MyApp.Repo.one(User) do
          :ok
        end
        """,
        """
        if MyApp.Repo.exists?(User) do
          :ok
        end
        """
      )

      assert_style(
        """
        if DB.Repo.one(from(u in User, where: u.active)) do
          :ok
        end
        """,
        """
        if DB.Repo.exists?(from(u in User, where: u.active)) do
          :ok
        end
        """
      )
    end

    test "rewrites Repo.one in unless statements" do
      assert_style(
        """
        unless Repo.one(User) do
          :ok
        end
        """,
        """
        if !Repo.exists?(User) do
          :ok
        end
        """
      )

      assert_style(
        """
        unless MyApp.Repo.one(User) do
          :ok
        end
        """,
        """
        if !MyApp.Repo.exists?(User) do
          :ok
        end
        """
      )

      assert_style(
        """
        unless DB.Repo.one(from(u in User, where: u.active)) do
          :ok
        end
        """,
        """
        if !DB.Repo.exists?(from(u in User, where: u.active)) do
          :ok
        end
        """
      )
    end

    test "rewrites Repo.one in complex conditional expressions" do
      assert_style(
        """
        if Repo.one(User) && other_condition do
          :ok
        end
        """,
        """
        if Repo.exists?(User) && other_condition do
          :ok
        end
        """
      )

      assert_style(
        """
        if other_condition || Repo.one(User) do
          :ok
        end
        """,
        """
        if other_condition || Repo.exists?(User) do
          :ok
        end
        """
      )

      assert_style(
        """
        unless !Repo.one(User) do
          :ok
        end
        """,
        """
        if Repo.exists?(User) do
          :ok
        end
        """
      )
    end

    test "preserves arguments and complex queries in conditionals" do
      assert_style(
        """
        if Repo.one(from(u in User, where: u.id == ^id, preload: :posts)) do
          :ok
        end
        """,
        """
        if Repo.exists?(from(u in User, where: u.id == ^id, preload: :posts)) do
          :ok
        end
        """
      )

      assert_style(
        """
        unless MyApp.Repo.one(User, timeout: 5000) do
          :ok
        end
        """,
        """
        if !MyApp.Repo.exists?(User, timeout: 5000) do
          :ok
        end
        """
      )
    end

    test "does not rewrite non-Repo modules in conditionals" do
      assert_style("""
      if User.one(query) do
        :ok
      end
      """)

      assert_style("""
      if Enum.one(query) do
        :ok
      end
      """)
    end

    test "respects inefficient_functions config for conditionals" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)

      assert_style("""
      if Repo.one(User) do
        :ok
      end
      """)

      assert_style(
        """
        unless MyApp.Repo.one(User) do
          :ok
        end
        """,
        """
        if !MyApp.Repo.one(User) do
          :ok
        end
        """
      )

      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)

      assert_style(
        """
        if Repo.one(User) do
          :ok
        end
        """,
        """
        if Repo.exists?(User) do
          :ok
        end
        """
      )

      assert_style(
        """
        unless MyApp.Repo.one(User) do
          :ok
        end
        """,
        """
        if !MyApp.Repo.exists?(User) do
          :ok
        end
        """
      )
    end

    test "handles multiple Repo.one calls in conditionals" do
      assert_style(
        """
        if Repo.one(User) && Repo.one(Post) do
          :ok
        end
        """,
        """
        if Repo.exists?(User) && Repo.exists?(Post) do
          :ok
        end
        """
      )

      assert_style(
        """
        unless Repo.one(User) || MyApp.Repo.one(Post) do
          :ok
        end
        """,
        """
        if !(Repo.exists?(User) || MyApp.Repo.exists?(Post)) do
          :ok
        end
        """
      )
    end

    test "does not rewrite Repo.get in conditionals when matching to its result" do
      assert_style("""
      if my_var = Repo.one(Post) do
        :ok
      end
      """)

      assert_style("""
      if my_var = Repo.one(Post) && another_condition? do
        :ok
      end
      """)

      assert_style("""
      if ^my_var = Repo.one(Post) do
        :ok
      end
      """)

      assert_style("""
      if %{name: "foo"} = Repo.one(Post) do
        :ok
      end
      """)

      assert_style("""
      if Repo.one(Post, timeout: 5000) = my_var do
        :ok
      end
      """)

      assert_style("""
      if Repo.one(from(p in Post, where: p.id == ^id), timeout: 5000) = my_var do
        :ok
      else
        :error
      end
      """)
    end

    test "handles piped Repo.one calls in conditionals" do
      assert_style(
        """
        if from(u in User, where: u.active) |> DB.Repo.one(timeout: 5000) do
          :ok
        end
        """,
        """
        if from(u in User, where: u.active) |> DB.Repo.exists?(timeout: 5000) do
          :ok
        end
        """
      )

      assert_style(
        """
        if User |> where(active: true) |> order_by(:inserted_at) |> Repo.one() && other_condition do
          :ok
        end
        """,
        """
        if User |> where(active: true) |> order_by(:inserted_at) |> Repo.exists?() && other_condition do
          :ok
        end
        """
      )
    end

    test "does not rewrite Repo.one in conditionals when the query might select a falsey value" do
      assert_style("""
      if Repo.one(query) do
        :ok
      end
      """)

      assert_style("""
      if Repo.one(from(u in User, where: u.id == ^id, select: u.is_admin)) && other_condition do
        :ok
      end
      """)

      assert_style("""
      if from(stuff) |> Repo.one() do
        :ok
      end
      """)

      assert_style("""
      if query |> MyApp.Repo.one() do
        :ok
      end
      """)

      assert_style("""
      if query |> transform() |> Repo.one() && other_condition do
        :ok
      end
      """)

      assert_style("""
      if User |> where(id: ^id) |> select(:is_admin) |> Repo.one() do
        :ok
      end
      """)
    end
  end

  describe "Map.get/3 with nil default rewrites" do
    test "rewrites Map.get(map, key, nil) to Map.get(map, key)" do
      assert_style("Map.get(map, :key, nil)", "Map.get(map, :key)")
      assert_style("Map.get(map, \"key\", nil)", "Map.get(map, \"key\")")
      assert_style("Map.get(map, key, nil)", "Map.get(map, key)")

      assert_style("map |> Map.get(:key, nil)", "map |> Map.get(:key)")
      assert_style("map |> Map.get(\"key\", nil)", "map |> Map.get(\"key\")")
      assert_style("map |> Map.get(key, nil)", "map |> Map.get(key)")
    end

    test "preserves Map.get with non-nil defaults" do
      assert_style("Map.get(map, key, default)")
      assert_style("Map.get(map, key, \"default\")")
      assert_style("Map.get(map, key, :default)")

      assert_style("map |> Map.get(key, default)")
      assert_style("map |> Map.get(key, \"default\")")
      assert_style("map |> Map.get(key, :default)")
    end
  end

  describe "Keyword.get/3 with nil default rewrites" do
    test "rewrites Keyword.get(kw, key, nil) to Keyword.get(kw, key)" do
      assert_style("Keyword.get(kw, :key, nil)", "Keyword.get(kw, :key)")
      assert_style("Keyword.get(kw, \"key\", nil)", "Keyword.get(kw, \"key\")")
      assert_style("Keyword.get(kw, key, nil)", "Keyword.get(kw, key)")

      assert_style("kw |> Keyword.get(:key, nil)", "kw |> Keyword.get(:key)")
      assert_style("kw |> Keyword.get(\"key\", nil)", "kw |> Keyword.get(\"key\")")
      assert_style("kw |> Keyword.get(key, nil)", "kw |> Keyword.get(key)")
    end

    test "preserves Keyword.get with non-nil defaults" do
      assert_style("Keyword.get(kw, key, default)")
      assert_style("Keyword.get(kw, key, \"default\")")
      assert_style("Keyword.get(kw, key, :default)")

      assert_style("kw |> Keyword.get(key, default)")
      assert_style("kw |> Keyword.get(key, \"default\")")
      assert_style("kw |> Keyword.get(key, :default)")
    end
  end

  describe "anonymous function capture rewrites" do
    test "rewrites &anon_func(&n) to &anon_func/n" do
      assert_style("&my_function(&1)", "&my_function/1")
      assert_style("&SomeModule.func(&1)", "&SomeModule.func/1")
      assert_style("&some_variable.(&1)", "some_variable")
      assert_style("&my_function(&2)", "&my_function/2")
      assert_style("&SomeModule.func(&2)", "&SomeModule.func/2")

      assert_style(
        """
        admin? = fn %{user_id: user_id} ->
          user_id == 1
        end

        Enum.any?(users, &admin?.(&1))
        """,
        """
        admin? = fn %{user_id: user_id} ->
          user_id == 1
        end

        Enum.any?(users, admin?)
        """
      )
    end

    test "works in various contexts" do
      assert_style("var |> func(&anon_func(&1))", "var |> func(&anon_func/1)")
      assert_style("my_func1(&my_func2(&2))", "my_func1(&my_func2/2)")
      assert_style("Enum.map(list, &String.upcase(&1))", "Enum.map(list, &String.upcase/1)")
    end

    test "respects inefficient_functions config" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)
      assert_style("&func(&1)")
      assert_style("&func(&2)")

      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)
      assert_style("&func(&1)", "&func/1")
      assert_style("&func(&2)", "&func/2")
    end

    test "does not rewrite more complex captures" do
      assert_style("&func(&1, &2)")
      assert_style("&func(&1 + 1)")
      assert_style("&func(some_arg, &1)")
      assert_style("&(&1 + &2)")
      assert_style("& &1.(&2)")
      assert_style("Enum.reduce(actions, 0, & &1.run/2)")
      assert_style("Enum.reduce(actions, state, & &1.run(&2))")
      assert_style("Enum.reduce(actions, state, & &1.run(&1, &2))")
    end

    test "does not rewrite captures of special forms" do
      assert_style("Enum.map(xs, &<<&1>>)")
      assert_style("Enum.map(xs, &{&1})")
      assert_style("Enum.map(xs, &<<&1::utf8>>)")
      assert_style("Enum.map(xs, &{&1, &2})")
      assert_style("Enum.map(xs, &[&1])")
      assert_style("Enum.map(xs, &%{a: &1})")
    end

    test "still rewrites captures of Kernel macros and operators" do
      assert_style("Enum.map(xs, &to_string(&1))", "Enum.map(xs, &to_string/1)")
      assert_style("Enum.map(xs, &is_nil(&1))", "Enum.map(xs, &is_nil/1)")
    end
  end

  describe "Enum.reduce summing => Enum.sum" do
    test "rewrites summing reducer with fn x, acc -> x + acc end" do
      assert_style(
        "Enum.reduce(enum, 0, fn x, acc -> x + acc end)",
        "Enum.sum(enum)"
      )
    end

    test "rewrites summing reducer with operands in either order" do
      assert_style(
        "Enum.reduce(enum, 0, fn x, acc -> acc + x end)",
        "Enum.sum(enum)"
      )
    end

    test "rewrites &(&1 + &2) capture" do
      assert_style("Enum.reduce(enum, 0, &(&1 + &2))", "Enum.sum(enum)")
      assert_style("Enum.reduce(enum, 0, &(&2 + &1))", "Enum.sum(enum)")
    end

    test "rewrites &+/2 and &Kernel.+/2 captures" do
      assert_style("Enum.reduce(enum, 0, &+/2)", "Enum.sum(enum)")
      assert_style("Enum.reduce(enum, 0, &Kernel.+/2)", "Enum.sum(enum)")
    end

    test "rewrites piped form" do
      assert_style(
        """
        string
        |> String.to_charlist()
        |> Enum.reduce(0, fn x, acc -> x + acc end)
        """,
        """
        string
        |> String.to_charlist()
        |> Enum.sum()
        """
      )
    end

    test "rewrites single-pipe form" do
      assert_style(
        "enum |> Enum.reduce(0, fn x, acc -> x + acc end)",
        "enum |> Enum.sum()"
      )
    end

    test "rewrites piped capture forms" do
      assert_style("enum |> Enum.reduce(0, &(&1 + &2))", "enum |> Enum.sum()")
      assert_style("enum |> Enum.reduce(0, &+/2)", "enum |> Enum.sum()")
    end

    test "does not rewrite a pipe-fed non-zero accumulator into Enum.sum/2" do
      # The inner node is `Enum.reduce(<acc>, &+/2)`: its first argument is the
      # accumulator (the enumerable is piped from the left), not the enumerable.
      # Rewriting would emit `enum |> Enum.sum(<acc>)` => `Enum.sum/2`, which
      # exists in no Elixir version. Only the zero-accumulator pure sum is
      # rewritten (handled at the pipe node, see below); every other initial
      # accumulator must be left intact.
      assert_style("enum |> Enum.reduce(0.0, &+/2)")
      assert_style("enum |> Enum.reduce(1, &+/2)")
      assert_style("enum |> Enum.reduce(acc, &+/2)")
      assert_style("enum |> Enum.reduce(%{}, fn x, acc -> x + acc end)")
      # lhs of the pipe is still traversed/untouched (subtree not skipped).
      assert_style("Enum.map(c, & &1.v) |> Enum.reduce(0.0, &+/2)")

      # The zero-accumulator pure-sum pipe is still rewritten.
      assert_style("enum |> Enum.reduce(0, &+/2)", "enum |> Enum.sum()")
    end

    test "rewrites Enum.reduce/2 summing form" do
      assert_style(
        "Enum.reduce(enum, fn x, acc -> x + acc end)",
        "Enum.sum(enum)"
      )

      assert_style("Enum.reduce(enum, &+/2)", "Enum.sum(enum)")
      assert_style("Enum.reduce(enum, &(&1 + &2))", "Enum.sum(enum)")

      assert_style(
        "enum |> Enum.reduce(fn x, acc -> x + acc end)",
        "enum |> Enum.sum()"
      )

      assert_style(
        """
        string
        |> String.to_charlist()
        |> Enum.reduce(fn x, acc -> x + acc end)
        """,
        """
        string
        |> String.to_charlist()
        |> Enum.sum()
        """
      )
    end

    test "does not rewrite when accumulator is not zero" do
      assert_style("Enum.reduce(enum, 1, fn x, acc -> x + acc end)")
      assert_style("Enum.reduce(enum, initial, fn x, acc -> x + acc end)")
    end

    test "does not rewrite when accumulator is 0.0 (preserves float type)" do
      assert_style("Enum.reduce(enum, 0.0, fn x, acc -> x + acc end)")
    end

    test "does not rewrite when body is not a simple sum of the two args" do
      assert_style("Enum.reduce(enum, 0, fn x, acc -> x - acc end)")
      assert_style("Enum.reduce(enum, 0, fn x, acc -> x * acc end)")
      assert_style("Enum.reduce(enum, 0, fn x, acc -> x + acc + 1 end)")
      assert_style("Enum.reduce(enum, 0, fn x, acc -> x + 1 end)")
      assert_style("Enum.reduce(enum, 0, fn x, _acc -> x end)")
      assert_style("Enum.reduce(enum, 0, fn x, _acc -> x + x end)")
      assert_style("Enum.reduce(enum, fn x, acc -> x - acc end)")
      assert_style("Enum.reduce(enum, fn x, acc -> x * acc end)")
      assert_style("Enum.reduce(enum, fn x, acc -> x + acc + 1 end)")
      assert_style("Enum.reduce(enum, fn x, acc -> x + 1 end)")
      assert_style("Enum.reduce(enum, fn x, _acc -> x end)")
      assert_style("Enum.reduce(enum, fn x, _acc -> x + x end)")
    end

    test "does not rewrite non-Enum modules" do
      assert_style("MyMod.reduce(enum, 0, fn x, acc -> x + acc end)")
    end

    test "does not rewrite when capture indices are wrong" do
      assert_style("Enum.reduce(enum, 0, &(&1 + &1))")
      assert_style("Enum.reduce(enum, 0, &(&1 + &3))")
    end

    test "respects inefficient_functions config" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)
      assert_style("Enum.reduce(enum, 0, fn x, acc -> x + acc end)")
      assert_style("enum |> Enum.reduce(0, &+/2)")

      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)
      assert_style("Enum.reduce(enum, 0, fn x, acc -> x + acc end)", "Enum.sum(enum)")
      assert_style("enum |> Enum.reduce(0, &+/2)", "enum |> Enum.sum()")
    end
  end

  describe "Map.new(Enum.group_by(...), counter) => Enum.frequencies_by" do
    setup do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)
      :ok
    end

    test "rewrites nested group_by and Map.new calls" do
      assert_style(
        "Map.new(Enum.group_by(seats, & &1.product_id), fn {product_id, seats} -> {product_id, length(seats)} end)",
        "Enum.frequencies_by(seats, & &1.product_id)"
      )

      assert_style(
        "Map.new(Enum.group_by(seats, &key/1), fn {k, v} -> {k, Enum.count(v)} end)",
        "Enum.frequencies_by(seats, &key/1)"
      )
    end

    test "recognizes Kernel.length" do
      assert_style(
        "Map.new(Enum.group_by(seats, & &1.product_id), fn {k, v} -> {k, Kernel.length(v)} end)",
        "Enum.frequencies_by(seats, & &1.product_id)"
      )
    end

    test "preserves comments in a multiline mapper" do
      assert_style(
        """
        Map.new(Enum.group_by(seats, & &1.product_id), fn {k, v} ->
          # note
          {k, length(v)}
        end)
        """,
        """
        # note
        Enum.frequencies_by(seats, & &1.product_id)
        """
      )
    end

    test "moves mapper comments above an assignment" do
      assert_style(
        """
        counts =
          Map.new(Enum.group_by(seats, & &1.product_id), fn {k, v} ->
            # note
            {k, length(v)}
          end)
        """,
        """
        # note
        counts =
          Enum.frequencies_by(seats, & &1.product_id)
        """
      )
    end

    test "leaves collectors that do more than count alone" do
      assert_style("Map.new(Enum.group_by(seats, & &1.id), fn {k, v} -> {k, length(v) * 2} end)")
      assert_style("Map.new(Enum.group_by(seats, & &1.id), fn {k, v} -> {k, Enum.count(v, & &1.active)} end)")
      assert_style("Map.new(Enum.group_by(seats, & &1.id), fn {k, v} -> {to_string(k), length(v)} end)")
      assert_style("Map.new(Enum.group_by(seats, & &1.id, & &1.name), fn {k, v} -> {k, length(v)} end)")
    end

    test "respects the inefficient_functions exclusion" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)

      assert_style("Map.new(Enum.group_by(seats, & &1.id), fn {k, v} -> {k, length(v)} end)")
    end
  end

  describe "Enum.sum/product(Enum.map/Stream.map) => Enum.sum_by/product_by" do
    setup do
      stub(Quokka.Config, :elixir_version, fn -> "1.18.0" end)
      :ok
    end

    test "rewrites nested map and aggregate calls" do
      for {aggregate, aggregate_by} <- [sum: :sum_by, product: :product_by],
          mapper_module <- ["Enum", "Stream"] do
        assert_style(
          "Enum.#{aggregate}(#{mapper_module}.map(groups, fn g -> length(g.rows) end))",
          "Enum.#{aggregate_by}(groups, fn g -> length(g.rows) end)"
        )
      end
    end

    test "preserves a multiline mapper and its comments" do
      assert_style(
        """
        Enum.sum(
          Enum.map(groups, fn group ->
            # Count every row in the group.
            length(group.rows)
          end)
        )
        """,
        """
        Enum.sum_by(
          groups,
          fn group ->
            # Count every row in the group.
            length(group.rows)
          end
        )
        """
      )
    end

    test "does not rewrite calls to other modules" do
      assert_style("Other.sum(Enum.map(groups, mapper))")
      assert_style("Enum.sum(Other.map(groups, mapper))")
    end

    test "does not rewrite before Enum.sum_by/2 is available" do
      stub(Quokka.Config, :elixir_version, fn -> "1.17.3" end)

      assert_style("Enum.sum(Enum.map(groups, mapper))")
      assert_style("Enum.product(Enum.map(groups, mapper))")
    end

    test "respects inefficient_functions config" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)

      assert_style("Enum.sum(Enum.map(groups, mapper))")
      assert_style("Enum.product(Enum.map(groups, mapper))")
    end
  end

  describe "Enum.reduce => Enum.sum_by/product_by" do
    setup do
      stub(Quokka.Config, :elixir_version, fn -> "1.18.0" end)
      :ok
    end

    test "rewrites acc + expr into Enum.sum_by" do
      assert_style(
        "Enum.reduce(items, 0, fn item, acc -> acc + item.count end)",
        "Enum.sum_by(items, fn item -> item.count end)"
      )
    end

    test "rewrites acc + expr into Enum.sum_by with more complex expression" do
      assert_style(
        "Enum.reduce(items, 0, fn item, acc -> acc + (item[\"amount\"] || 0) end)",
        "Enum.sum_by(items, fn item -> item[\"amount\"] || 0 end)"
      )
    end

    test "rewrites expr + acc into Enum.sum_by" do
      assert_style(
        "Enum.reduce(items, 0, fn item, acc -> item.count + acc end)",
        "Enum.sum_by(items, fn item -> item.count end)"
      )
    end

    test "rewrites the piped form" do
      assert_style(
        "items |> Enum.reduce(0, fn item, acc -> acc + item.count end)",
        "items |> Enum.sum_by(fn item -> item.count end)"
      )
    end

    test "rewrites acc * expr into Enum.product_by" do
      assert_style(
        "Enum.reduce(items, 1, fn item, acc -> acc * item.n end)",
        "Enum.product_by(items, fn item -> item.n end)"
      )
    end

    test "preserves preceding statements and drops the accumulator" do
      assert_style(
        """
        Enum.reduce(ids, 0, fn id, acc ->
          {:ok, c} = fetch(id)
          acc + c
        end)
        """,
        """
        Enum.sum_by(ids, fn id ->
          {:ok, c} = fetch(id)
          c
        end)
        """
      )
    end

    test "leaves the bare acc + item case for the Enum.sum rewrite" do
      assert_style("Enum.reduce(items, 0, fn item, acc -> acc + item end)", "Enum.sum(items)")
    end

    test "leaves a non-identity initial value untouched" do
      assert_style("Enum.reduce(items, 5, fn item, acc -> acc + item.count end)")
      assert_style("Enum.reduce(items, 0, fn item, acc -> acc * item.n end)")
    end

    test "leaves an expression that references the accumulator" do
      assert_style("Enum.reduce(items, 0, fn item, acc -> acc + acc end)")
    end

    test "leaves subtraction untouched" do
      assert_style("Enum.reduce(items, 0, fn item, acc -> acc - item.count end)")
    end

    test "leaves reductions untouched before Elixir 1.18" do
      stub(Quokka.Config, :elixir_version, fn -> "1.17.3" end)

      assert_style("Enum.reduce(items, 0, fn item, acc -> acc + item.count end)")
      assert_style("items |> Enum.reduce(1, fn item, acc -> acc * item.n end)")
    end
  end

  describe "Enum.reduce => Map.new" do
    test "rewrites an empty-map accumulator built with Map.put" do
      assert_style(
        "Enum.reduce(items, %{}, fn item, acc -> Map.put(acc, item.k, item.v) end)",
        "Map.new(items, fn item -> {item.k, item.v} end)"
      )
    end

    test "rewrites the piped form" do
      assert_style(
        "list |> Enum.reduce(%{}, fn x, acc -> Map.put(acc, x.id, x) end)",
        "list |> Map.new(fn x -> {x.id, x} end)"
      )
    end

    test "emits valid tuple AST when the reduction is nested in a map value" do
      assert_style(
        """
        %{
          type: "array",
          items:
            fields
            |> Enum.reduce(%{}, fn field, items ->
              Map.put(items, field.name, field_spec(field, opts))
            end)
        }
        """,
        """
        %{
          type: "array",
          items:
            fields
            |> Map.new(fn field ->
              {field.name, field_spec(field, opts)}
            end)
        }
        """
      )
    end

    test "leaves a frequency counter whose value reads the accumulator" do
      assert_style("Enum.reduce(items, %{}, fn item, acc -> Map.put(acc, item.k, Map.get(acc, item.k, 0) + 1) end)")
    end

    test "leaves a conditional Map.put (a filter/reject shape)" do
      assert_style(
        "Enum.reduce(items, %{}, fn item, acc -> if item.ok?, do: Map.put(acc, item.k, item.v), else: acc end)"
      )
    end

    test "leaves a non-empty initial map untouched" do
      assert_style("Enum.reduce(items, %{a: 1}, fn item, acc -> Map.put(acc, item.k, item.v) end)")
    end
  end

  describe "Enum.reduce => Enum.count" do
    test "rewrites an if that increments by one" do
      assert_style(
        "Enum.reduce(items, 0, fn item, acc -> if item.ok?, do: acc + 1, else: acc end)",
        "Enum.count(items, fn item -> item.ok? end)"
      )
    end

    test "leaves an increment by more than one" do
      assert_style("Enum.reduce(items, 0, fn item, acc -> if item.ok?, do: acc + 2, else: acc end)")
    end

    test "leaves the unconditional acc + 1 form" do
      assert_style("Enum.reduce(items, 0, fn item, acc -> acc + 1 end)")
    end
  end

  describe "Enum.reduce with boolean operators" do
    test "leaves ||, or, &&, and reductions untouched" do
      assert_style("Enum.reduce(items, false, fn item, acc -> acc || item.ok? end)")
      assert_style("Enum.reduce(items, false, fn item, acc -> acc or item.ok? end)")
      assert_style("Enum.reduce(items, true, fn item, acc -> acc && item.ok? end)")
      assert_style("Enum.reduce(items, true, fn item, acc -> acc and item.ok? end)")
    end

    test "preserves the reducer's non-boolean return value" do
      assert_style("Enum.reduce([:truthy], false, fn item, acc -> acc || item end)")
    end

    test "preserves full traversal of streams" do
      assert_style("Enum.reduce(Stream.map(items, &tap/1), false, fn item, acc -> acc || item.ok? end)")
    end

    test "preserves reducer pattern matching for every item" do
      assert_style("Enum.reduce(items, false, fn %{ok?: ok?}, acc -> acc || ok? end)")
    end
  end

  describe "Enum.reduce => Enum.map" do
    test "rewrites the order-preserving acc ++ [expr] append form" do
      assert_style(
        "Enum.reduce(items, [], fn item, acc -> acc ++ [item.name] end)",
        "Enum.map(items, fn item -> item.name end)"
      )
    end

    test "leaves the [expr | acc] prepend form (needs an external Enum.reverse)" do
      assert_style("Enum.reduce(items, [], fn item, acc -> [item.name | acc] end)")
    end

    test "leaves a multi-element append (a flat_map shape)" do
      assert_style("Enum.reduce(items, [], fn item, acc -> acc ++ [item.a, item.b] end)")
    end
  end

  describe "Enum.reduce simplifications leave non-simplifiable reduces alone" do
    test "reducer captured as a function reference" do
      assert_style("Enum.reduce(items, %{}, &handle/2)")
    end

    test "reducer with an accumulator pattern instead of a plain variable" do
      assert_style("Enum.reduce(items, {[], []}, fn item, {a, b} -> {[item | a], b} end)")
    end

    test "respects inefficient_functions config" do
      stub(Quokka.Config, :elixir_version, fn -> "1.18.0" end)
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)
      assert_style("Enum.reduce(items, 0, fn item, acc -> acc + item.count end)")
      assert_style("Enum.reduce(items, %{}, fn item, acc -> Map.put(acc, item.k, item.v) end)")

      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)

      assert_style(
        "Enum.reduce(items, 0, fn item, acc -> acc + item.count end)",
        "Enum.sum_by(items, fn item -> item.count end)"
      )
    end
  end

  describe "String.starts_with?/ends_with?/contains? or-chains => list form" do
    test "combines two single-string checks" do
      for function <- [:starts_with?, :ends_with?, :contains?] do
        assert_style(
          ~s|String.#{function}(foo, "bar") or String.#{function}(foo, "baz")|,
          ~s|String.#{function}(foo, ["bar", "baz"])|
        )

        assert_style(
          ~s'String.#{function}(foo, "bar") || String.#{function}(foo, "baz")',
          ~s|String.#{function}(foo, ["bar", "baz"])|
        )
      end
    end

    test "combines a list and a single string" do
      for function <- [:starts_with?, :ends_with?, :contains?] do
        assert_style(
          ~s|String.#{function}(foo, ["bar", "baz"]) or String.#{function}(foo, "bop")|,
          ~s|String.#{function}(foo, ["bar", "baz", "bop"])|
        )
      end
    end

    test "combines a single string and a list" do
      assert_style(
        ~s|String.starts_with?(foo, "bar") or String.starts_with?(foo, ["baz", "bop"])|,
        ~s|String.starts_with?(foo, ["bar", "baz", "bop"])|
      )
    end

    test "combines two lists" do
      assert_style(
        ~s|String.ends_with?(foo, ["bar", "baz"]) or String.ends_with?(foo, ["bop", "whiz"])|,
        ~s|String.ends_with?(foo, ["bar", "baz", "bop", "whiz"])|
      )
    end

    test "combines a chain of three or more" do
      assert_style(
        ~s'String.starts_with?(foo, "a") or String.starts_with?(foo, "b") || String.starts_with?(foo, "c")',
        ~s|String.starts_with?(foo, ["a", "b", "c"])|
      )

      combiners =
        Stream.repeatedly(fn -> Enum.random([:or, :||]) end)
        |> Stream.take(4)

      a_through_d =
        combiners
        |> Enum.zip_with(["a", "b", ["c"], "d"], fn combiner, arg ->
          ~s'String.starts_with?(foo, #{inspect(arg)}) #{combiner} '
        end)

      assert_style(
        ~s'#{a_through_d} String.starts_with?(foo, "e") ',
        ~s|String.starts_with?(foo, ["a", "b", "c", "d", "e"])|
      )
    end

    test "works with a non-variable subject" do
      assert_style(
        ~s|String.starts_with?(get_str(), "bar") or String.starts_with?(get_str(), "baz")|,
        ~s|String.starts_with?(get_str(), ["bar", "baz"])|
      )
    end

    test "does not touch chains with a non-literal sought argument" do
      assert_style(~s|String.ends_with?(foo, bar) or String.ends_with?(foo, baz)|)
      assert_style(~s'String.starts_with?(foo, "bar") || String.starts_with?(foo, baz)')
      assert_style(~s|String.contains?(foo, [bar, "baz"]) or String.contains?(foo, "bop")|)
    end

    test "does not combine mismatched functions" do
      assert_style(~s|String.starts_with?(foo, "bar") or String.ends_with?(foo, "baz")|)
      assert_style(~s|String.contains?(foo, "bar") or String.starts_with?(foo, "baz")|)
      assert_style(~s'String.contains?(foo, "bar") || String.ends_with?(foo, "baz")')
    end

    test "does not combine mismatched subjects" do
      assert_style(~s|String.starts_with?(foo, "bar") or String.starts_with?(bar, "baz")|)
    end

    test "only combines adjacent matches in a mixed chain" do
      assert_style(
        ~s|String.starts_with?(foo, "a") or flag or String.starts_with?(foo, "b") or String.starts_with?(foo, "c")|,
        ~s|String.starts_with?(foo, "a") or flag or String.starts_with?(foo, ["b", "c"])|
      )
    end

    test "preserves || vs or operators between non-merged operands" do
      assert_style(
        ~s|opts[:force] \|\| String.ends_with?(path, ".ex") or String.ends_with?(path, ".exs")|,
        ~s|opts[:force] \|\| String.ends_with?(path, [".ex", ".exs"])|
      )

      assert_style(
        ~s|flag or String.starts_with?(s, "a") \|\| String.starts_with?(s, "b")|,
        ~s|flag or String.starts_with?(s, ["a", "b"])|
      )

      # Elixir 1.19+ adds clarifying parens around mixed `||`/`or` on the left; match the host formatter.
      expected_or =
        ~s|(x \|\| y) or String.starts_with?(s, ["a", "b"])|
        |> Code.format_string!()
        |> IO.iodata_to_binary()

      assert_style(
        ~s|(x \|\| y) or String.starts_with?(s, "a") or String.starts_with?(s, "b")|,
        expected_or
      )

      expected_bar =
        ~s|(a or b) \|\| String.starts_with?(s, ["a", "b"])|
        |> Code.format_string!()
        |> IO.iodata_to_binary()

      assert_style(
        ~s|(a or b) \|\| String.starts_with?(s, "a") \|\| String.starts_with?(s, "b")|,
        expected_bar
      )

      assert_style(
        ~s|x \|\| (String.ends_with?(s, "a") or String.starts_with?(s, "b") or String.starts_with?(s, "c"))|,
        ~s|x \|\| (String.ends_with?(s, "a") or String.starts_with?(s, ["b", "c"]))|
      )

      assert_style(
        ~s|String.starts_with?(s, "a") \|\| (String.starts_with?(s, "b") or String.starts_with?(s, "c"))|,
        ~s|String.starts_with?(s, ["a", "b", "c"])|
      )
    end

    test "respects inefficient_functions config" do
      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> false end)
      assert_style(~s|String.starts_with?(foo, "bar") or String.starts_with?(foo, "baz")|)

      stub(Quokka.Config, :inefficient_function_rewrites?, fn -> true end)

      assert_style(
        ~s|String.starts_with?(foo, "bar") or String.starts_with?(foo, "baz")|,
        ~s|String.starts_with?(foo, ["bar", "baz"])|
      )
    end
  end

  describe "~w sigils => literal lists" do
    test "rewrites words to strings" do
      assert_style("@person_keys ~w(name github slack_id)", ~s|@person_keys ["name", "github", "slack_id"]|)
      assert_style("~w(name github slack_id)s", ~s|["name", "github", "slack_id"]|)
    end

    test "rewrites words to atoms" do
      assert_style(
        "@roles ~w(developer qa_engineer pm em designer)a",
        "@roles [:developer, :qa_engineer, :pm, :em, :designer]"
      )
    end

    test "quotes atoms that need it" do
      assert_style("~w(foo-bar Foo.Bar && <<~ nil)a", ~s|[:"foo-bar", :"Foo.Bar", :&&, :<<~, nil]|)
    end

    test "escapes double quotes" do
      assert_style(~S|~w(say"hi")|, ~S|["say\"hi\""]|)
      assert_style(~S|~w(say"hi")a|, ~S|[:"say\"hi\""]|)
      assert_style(~S|~w"say\"hi\""|, ~S|["say\"hi\""]|)
    end

    test "unescapes escaped delimiters" do
      assert_style(~S|~w(foo\)bar)|, ~S|["foo)bar"]|)
      assert_style(~S/~w|foo\|bar|a/, ~S/[:"foo|bar"]/)
    end

    test "handles every delimiter" do
      for {open, close} <- [
            {"(", ")"},
            {"[", "]"},
            {"{", "}"},
            {"<", ">"},
            {"|", "|"},
            {"/", "/"},
            {~s|"|, ~s|"|},
            {"'", "'"}
          ] do
        assert_style("~w#{open}foo bar#{close}a", "[:foo, :bar]")
      end
    end

    test "empty sigils" do
      assert_style("~w()", "[]")
      assert_style("~w()a", "[]")
    end

    test "keeps a sigil that opens with a newline multi-line" do
      assert_style(
        """
        @keys ~w(
          foo
          bar baz
        )a
        """,
        """
        @keys [
          :foo,
          :bar,
          :baz
        ]
        """
      )

      assert_style(
        ~s'''
        @keys ~w"""
        foo
        bar
        """
        ''',
        """
        @keys [
          "foo",
          "bar"
        ]
        """
      )
    end

    test "joins words that were only wrapped for length" do
      assert_style(
        """
        ~w(foo bar
           baz)a
        """,
        "[:foo, :bar, :baz]"
      )
    end

    test "rewrites sigils in guards" do
      assert_style("def foo(x) when x in ~w(a b)a, do: x", "def foo(x) when x in [:a, :b], do: x")
    end

    test "works with # quokka:sort" do
      assert_style(
        """
        # quokka:sort
        @roles ~w(pm developer designer)a
        """,
        """
        # quokka:sort
        @roles [:designer, :developer, :pm]
        """
      )

      assert_style(
        """
        # quokka:sort
        @roles ~w(
          pm
          developer
          designer
        )a
        """,
        """
        # quokka:sort
        @roles [
          :designer,
          :developer,
          :pm
        ]
        """
      )
    end

    test "leaves interpolated sigils alone" do
      assert_style(~S|~w(foo #{bar} baz)|)
      assert_style(~S|~w(foo #{bar} baz)a|)
    end

    test "leaves sigils with escape sequences alone" do
      # `\s` is whitespace once unescaped, so these aren't the words they look like
      assert_style(~S|~w(foo\sbar)|)
      assert_style(~S|~w(foo\tbar)a|)
      assert_style(~S|~w(foo\\bar)|)
    end

    test "leaves charlist sigils and ~W alone" do
      assert_style("~w(foo bar)c")
      assert_style("~W(foo bar)")
    end

    test "respects the :sigils config" do
      stub(Quokka.Config, :sigils?, fn -> false end)
      assert_style("~w(foo bar)a")
    end
  end
end
