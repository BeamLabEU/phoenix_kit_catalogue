defmodule PhoenixKitCatalogue.Import.MapperTest do
  use ExUnit.Case, async: true

  alias PhoenixKitCatalogue.Import.Mapper
  alias PhoenixKitCatalogue.Schemas.Item

  describe "auto_detect_mappings/1" do
    test "detects English headers" do
      headers = ["Name", "Description", "SKU", "Price", "Unit"]
      mappings = Mapper.auto_detect_mappings(headers)

      targets = Enum.map(mappings, & &1.target)
      assert :name in targets
      assert :sku in targets
      assert :base_price in targets
      assert :unit in targets
    end

    test "detects Estonian headers" do
      headers = ["Artikkel", "Kirjeldus", "Ühik", "Hind teile ilma km-ta"]
      mappings = Mapper.auto_detect_mappings(headers)

      assert Enum.find(mappings, &(&1.header == "Artikkel")).target == :sku
      assert Enum.find(mappings, &(&1.header == "Kirjeldus")).target == :name
      assert Enum.find(mappings, &(&1.header == "Ühik")).target == :unit
      assert Enum.find(mappings, &(&1.header == "Hind teile ilma km-ta")).target == :base_price
    end

    test "detects German headers" do
      headers = ["Bezeichnung", "Artikelnr", "Einheit", "Preis"]
      mappings = Mapper.auto_detect_mappings(headers)

      targets = Enum.map(mappings, & &1.target)
      assert :name in targets
      assert :sku in targets
      assert :unit in targets
      assert :base_price in targets
    end

    test "detects markup columns by common synonyms" do
      headers = ["Name", "SKU", "Markup", "Price"]
      mappings = Mapper.auto_detect_mappings(headers)

      markup = Enum.find(mappings, &(&1.header == "Markup"))
      assert markup.target == :markup_percentage
    end

    test "detects manufacturer columns by common synonyms" do
      headers = ["Name", "Manufacturer", "Tootja", "Hersteller"]
      mappings = Mapper.auto_detect_mappings(headers)

      # First match wins (auto_detect_mappings doesn't double-assign)
      manufacturer_targets = Enum.filter(mappings, &(&1.target == :manufacturer))
      assert length(manufacturer_targets) == 1
      assert hd(manufacturer_targets).header == "Manufacturer"
    end

    test "detects supplier columns by common synonyms" do
      headers = ["Name", "Supplier"]
      mappings = Mapper.auto_detect_mappings(headers)

      supplier = Enum.find(mappings, &(&1.header == "Supplier"))
      assert supplier.target == :supplier
    end

    test "skips unknown headers" do
      headers = ["Random Column", "Another One"]
      mappings = Mapper.auto_detect_mappings(headers)
      assert Enum.all?(mappings, &(&1.target == :skip))
    end

    test "does not assign same target twice" do
      headers = ["Name", "Product Name", "Description"]
      mappings = Mapper.auto_detect_mappings(headers)

      name_count = Enum.count(mappings, &(&1.target == :name))
      assert name_count == 1
    end
  end

  describe "normalize_price/1" do
    test "parses decimal dot notation" do
      assert {:ok, d} = Mapper.normalize_price("4.88")
      assert Decimal.equal?(d, Decimal.new("4.88"))
    end

    test "parses decimal comma notation" do
      assert {:ok, d} = Mapper.normalize_price("4,88")
      assert Decimal.equal?(d, Decimal.new("4.88"))
    end

    test "strips currency symbols" do
      assert {:ok, d} = Mapper.normalize_price("€4.88")
      assert Decimal.equal?(d, Decimal.new("4.88"))
    end

    test "handles thousands separator with dot decimal" do
      assert {:ok, d} = Mapper.normalize_price("1,234.56")
      assert Decimal.equal?(d, Decimal.new("1234.56"))
    end

    test "handles European thousands separator with comma decimal" do
      assert {:ok, d} = Mapper.normalize_price("1.234,56")
      assert Decimal.equal?(d, Decimal.new("1234.56"))
    end

    test "handles European format with currency symbol and whitespace" do
      assert {:ok, d} = Mapper.normalize_price("€ 1.299,00")
      assert Decimal.equal?(d, Decimal.new("1299.00"))
    end

    test "handles multiple thousands groups in both conventions" do
      assert {:ok, eu} = Mapper.normalize_price("1.234.567,89")
      assert Decimal.equal?(eu, Decimal.new("1234567.89"))

      assert {:ok, us} = Mapper.normalize_price("1,234,567.89")
      assert Decimal.equal?(us, Decimal.new("1234567.89"))
    end

    test "handles whitespace" do
      assert {:ok, d} = Mapper.normalize_price("  4.88  ")
      assert Decimal.equal?(d, Decimal.new("4.88"))
    end

    test "rejects non-numeric" do
      assert :error = Mapper.normalize_price("abc")
    end

    test "rejects negative prices" do
      assert :error = Mapper.normalize_price("-5.00")
    end

    test "handles zero" do
      assert {:ok, d} = Mapper.normalize_price("0")
      assert Decimal.equal?(d, Decimal.new("0"))
    end

    # Decimal parses these too; comparing a NaN raises.
    for value <- ["NaN", "nan", "Inf", "-inf", "Infinity"] do
      test "rejects #{value}" do
        assert :error = Mapper.normalize_price(unquote(value))
      end
    end
  end

  # The locales with a catalogue under priv/gettext.
  defp shipped_locales do
    dir = Application.app_dir(:phoenix_kit_catalogue, "priv/gettext")
    for name <- File.ls!(dir), File.dir?(Path.join(dir, name)), do: name
  end

  describe "normalize_unit/2" do
    test "maps Estonian TK to piece" do
      assert Mapper.normalize_unit("TK") == "piece"
      assert Mapper.normalize_unit("Weeks") == "week"
      assert Mapper.normalize_unit("MONTHS") == "month"
      assert Mapper.normalize_unit("years") == "year"

      for {label, code} <- [
            {"d", "day"},
            {"päeva", "day"},
            {"Päevad", "day"},
            {"дней", "day"},
            {"дня", "day"},
            {"Tage", "day"},
            {"jours", "day"},
            {"днів", "day"},
            {"недель", "week"},
            {"Wochen", "week"},
            {"semaines", "week"},
            {"тижнів", "week"},
            {"месяцев", "month"},
            {"Monate", "month"},
            {"mois", "month"},
            {"місяців", "month"},
            {"лет", "year"},
            {"Jahre", "year"},
            {"ans", "year"},
            {"років", "year"},
            {"wk", "week"},
            {"mo", "month"},
            {"yr", "year"},
            {"дни", "day"},
            {"недели", "week"},
            {"месяца", "month"},
            {"года", "year"},
            {"Год", "year"},
            {"années", "year"},
            {"тижні", "week"},
            {"роки", "year"},
            {"nädalat", "week"},
            {"kuud", "month"},
            {"aastat", "year"},
            {"ДНЕЙ", "day"},
            {"pa\u0308eva", "day"}
          ] do
        assert Mapper.normalize_unit(label) == code, label
      end
    end

    test "maps KMPL to set" do
      assert Mapper.normalize_unit("KMPL") == "set"
    end

    test "maps m² to m2" do
      assert Mapper.normalize_unit("m²") == "m2"
    end

    test "maps jm to running_meter" do
      assert Mapper.normalize_unit("jm") == "running_meter"
    end

    test "defaults unknown to piece" do
      assert Mapper.normalize_unit("boxes") == "piece"
    end

    test "uses custom unit_map first" do
      assert Mapper.normalize_unit("KMPL", %{"KMPL" => "m2"}) == "m2"
    end

    test "is case-insensitive" do
      assert Mapper.normalize_unit("tk") == "piece"
      assert Mapper.normalize_unit("Tk") == "piece"
    end

    test "maps the new service-unit aliases" do
      for alias_value <- ~w(h tund tundi ч час) do
        assert Mapper.normalize_unit(alias_value) == "hour", "#{alias_value} should map to hour"
      end

      for alias_value <- ["teenus", "усл", "усл.", "услуга"] do
        assert Mapper.normalize_unit(alias_value) == "service",
               "#{alias_value} should map to service"
      end

      for alias_value <- ["väljasõit", "выезд"] do
        assert Mapper.normalize_unit(alias_value) == "visit",
               "#{alias_value} should map to visit"
      end

      for alias_value <- ["km", "км"] do
        assert Mapper.normalize_unit(alias_value) == "km", "#{alias_value} should map to km"
      end
    end

    test "maps the new goods-unit aliases" do
      for alias_value <- ["pakk", "pk", "уп", "уп.", "упак", "упаковка"] do
        assert Mapper.normalize_unit(alias_value) == "pack",
               "#{alias_value} should map to pack"
      end

      for alias_value <- ["rull", "рулон"] do
        assert Mapper.normalize_unit(alias_value) == "roll",
               "#{alias_value} should map to roll"
      end

      for alias_value <- ["kg", "кг"] do
        assert Mapper.normalize_unit(alias_value) == "kg", "#{alias_value} should map to kg"
      end

      for alias_value <- ["l", "liiter", "л", "литр"] do
        assert Mapper.normalize_unit(alias_value) == "litre",
               "#{alias_value} should map to litre"
      end

      for alias_value <- ["m3", "m³", "м3", "м³", "kuupmeeter"] do
        assert Mapper.normalize_unit(alias_value) == "m3", "#{alias_value} should map to m3"
      end
    end

    # Export writes the code (`"hour"`), and the tables show `unit_label/1`
    # (`"h"`, de `"Std."`, fr `"prestation"`). An unknown label becomes
    # "piece", so each of those has to come back as the same code.
    test "every allowed unit code and its English label round-trip" do
      for code <- Item.allowed_units() do
        assert Mapper.normalize_unit(code) == code
        assert Mapper.normalize_unit(Item.unit_label(code)) == code
      end
    end

    # Every locale the module ships and every unit, not a hand-kept list of
    # either: a locale or a unit added later is covered the day it lands.
    test "every unit's label round-trips under each shipped locale" do
      for locale <- shipped_locales(), code <- Item.allowed_units() do
        {label, unit, pro100} =
          Gettext.with_locale(PhoenixKitCatalogue.Gettext, locale, fn ->
            label = Item.unit_label(code)
            {label, Mapper.normalize_unit(label), Mapper.resolve_pro100_unit(label)}
          end)

        assert unit == code,
               "#{locale} label #{inspect(label)} for #{code} became #{inspect(unit)}"

        assert pro100 == {:ok, code}
      end
    end

    # "год" is the hour's label in Ukrainian and a year in Russian. The
    # alias table knows no language, so the locale decides: an hourly
    # price must not come back from a Ukrainian export as a yearly one.
    test "a label two languages read differently is the operator's own" do
      uk = fn fun -> Gettext.with_locale(PhoenixKitCatalogue.Gettext, "uk", fun) end
      ru = fn fun -> Gettext.with_locale(PhoenixKitCatalogue.Gettext, "ru", fun) end

      assert uk.(fn -> Mapper.normalize_unit("год") end) == "hour"
      assert uk.(fn -> Mapper.resolve_pro100_unit("Год") end) == {:ok, "hour"}
      assert ru.(fn -> Mapper.normalize_unit("год") end) == "year"
      assert ru.(fn -> Mapper.resolve_pro100_unit("год") end) == {:ok, "year"}
      # No locale to go by: the table's answer, the Russian reading.
      assert Mapper.normalize_unit("год") == "year"
    end

    # The same clash for any other label would change what an import reads
    # depending on who runs it: it must be a decision, not an accident of
    # a new translation.
    test "the Ukrainian hour is the only label the alias table reads differently" do
      table = fn label ->
        Gettext.with_locale(PhoenixKitCatalogue.Gettext, "en", fn ->
          Mapper.resolve_pro100_unit(label)
        end)
      end

      clashes =
        for locale <- shipped_locales(),
            code <- Item.allowed_units(),
            label =
              Gettext.with_locale(PhoenixKitCatalogue.Gettext, locale, fn ->
                Item.unit_label(code)
              end),
            {:ok, other} = table.(label),
            other != code do
          {locale, label, code, other}
        end

      assert clashes == [{"uk", "год", "hour", "year"}]
    end

    # The import page has its own language: the admin's UI locale must not
    # decide how a Ukrainian file reads.
    test "the import's language decides the label, not the UI locale" do
      ru = fn fun -> Gettext.with_locale(PhoenixKitCatalogue.Gettext, "ru", fun) end
      uk = fn fun -> Gettext.with_locale(PhoenixKitCatalogue.Gettext, "uk", fun) end

      assert ru.(fn -> Mapper.normalize_unit("год", %{}, language: "uk") end) == "hour"
      assert ru.(fn -> Mapper.normalize_unit("Год", %{}, language: "uk-UA") end) == "hour"
      assert uk.(fn -> Mapper.normalize_unit("год", %{}, language: "ru") end) == "year"
      assert uk.(fn -> Mapper.normalize_unit("год", %{}, language: "en") end) == "year"
      # The admin's own mapping still wins.
      assert Mapper.normalize_unit("год", %{"год" => "piece"}, language: "uk") == "piece"

      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Unit", target: :unit},
        %{column_index: 2, header: "Cost unit", target: :supplier_cost_unit}
      ]

      plan =
        ru.(fn ->
          Mapper.build_import_plan(mappings, [["Монтаж", "год", "год"]], language: "uk")
        end)

      assert [%{unit: "hour", _supplier_terms: %{"cost_unit" => "hour"}}] = plan.items
    end

    test "the cost unit of a supplier row follows the locale too" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Cost unit", target: :supplier_cost_unit}
      ]

      plan = fn locale ->
        Gettext.with_locale(PhoenixKitCatalogue.Gettext, locale, fn ->
          Mapper.build_import_plan(mappings, [["Paigaldus", "год"]])
        end)
      end

      assert [%{_supplier_terms: %{"cost_unit" => "hour"}}] = plan.("uk").items
      assert [%{_supplier_terms: %{"cost_unit" => "year"}}] = plan.("ru").items
    end

    test "the hour has the plural and written-out forms the other time units have" do
      for label <-
            ~w(hours Tunnid часа часов Stunde Stunden heure Heures год. Година години годин) do
        assert Mapper.normalize_unit(label) == "hour", "#{inspect(label)} is not an hour"
      end
    end
  end

  describe "build_import_plan/3" do
    test "builds valid items from mapped rows" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "SKU", target: :sku},
        %{column_index: 2, header: "Price", target: :base_price}
      ]

      rows = [
        ["Oak Panel", "OAK-18", "4.88"],
        ["Birch Veneer", "BV-01", "3.50"]
      ]

      plan = Mapper.build_import_plan(mappings, rows)
      assert plan.stats.total == 2
      assert plan.stats.valid == 2
      assert plan.stats.invalid == 0
      assert length(plan.items) == 2

      item = List.first(plan.items)
      assert item.name == "Oak Panel"
      assert item.sku == "OAK-18"
      assert Decimal.equal?(item.base_price, Decimal.new("4.88"))
    end

    test "reports error for missing name" do
      mappings = [
        %{column_index: 0, header: "SKU", target: :sku}
      ]

      rows = [["OAK-18"]]

      plan = Mapper.build_import_plan(mappings, rows)
      assert plan.stats.invalid == 1
      assert [{1, :missing_item_name}] = plan.errors
    end

    test "extracts categories to create" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Category", target: :category}
      ]

      rows = [
        ["Item 1", "Hooks"],
        ["Item 2", "Hinges"],
        ["Item 3", "Hooks"]
      ]

      plan = Mapper.build_import_plan(mappings, rows)
      assert plan.categories_to_create == ["Hinges", "Hooks"]
    end

    test "stores unit with original in data" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Unit", target: :unit}
      ]

      rows = [["Panel", "TK"]]
      plan = Mapper.build_import_plan(mappings, rows)

      item = List.first(plan.items)
      assert item.unit == "piece"
      assert item.data["original_unit"] == "TK"
    end

    test "stores custom fields in data" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Color", target: {:data, "color"}}
      ]

      rows = [["Panel", "Oak Natural"]]
      plan = Mapper.build_import_plan(mappings, rows)

      item = List.first(plan.items)
      assert item.data["color"] == "Oak Natural"
    end

    test "skips columns mapped to skip" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Internal", target: :skip}
      ]

      rows = [["Panel", "secret data"]]
      plan = Mapper.build_import_plan(mappings, rows)

      item = List.first(plan.items)
      refute Map.has_key?(item, :internal)
    end

    test "parses markup_percentage when mapped" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Markup", target: :markup_percentage}
      ]

      rows = [
        ["Override Item", "50"],
        ["Zero Override", "0"],
        ["Inherit", ""]
      ]

      plan = Mapper.build_import_plan(mappings, rows)
      assert plan.stats.valid == 3

      [override, zero, inherit] = plan.items
      assert Decimal.equal?(override.markup_percentage, Decimal.new("50"))
      assert Decimal.equal?(zero.markup_percentage, Decimal.new("0"))
      # Blank cell → no override key set, so the changeset will leave NULL
      refute Map.has_key?(inherit, :markup_percentage)
    end

    test "parses markup with comma-decimal notation" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Markup", target: :markup_percentage}
      ]

      plan = Mapper.build_import_plan(mappings, [["Item", "12,5"]])
      assert plan.stats.valid == 1
      assert Decimal.equal?(hd(plan.items).markup_percentage, Decimal.new("12.5"))
    end

    test "a blank price cell is a row without a price" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Price", target: :base_price}
      ]

      plan = Mapper.build_import_plan(mappings, [["On request", "  "], ["Priced", "4,50"]])
      assert plan.stats.valid == 2
      assert [on_request, priced] = plan.items
      refute Map.has_key?(on_request, :base_price)
      assert Decimal.equal?(priced.base_price, Decimal.new("4.50"))
    end

    test "a price or markup too wide for its column is a row error" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Price", target: :base_price},
        %{column_index: 2, header: "Markup", target: :markup_percentage}
      ]

      plan =
        Mapper.build_import_plan(mappings, [
          ["Wide price", "10000000000", ""],
          ["Wide markup", "1", "100000"],
          ["Fits", "9999999999.99", "99999.99"]
        ])

      assert plan.stats.valid == 1

      assert [{1, {:invalid_price, "10000000000"}}, {2, {:invalid_markup, "100000"}}] =
               plan.errors
    end

    test "rejects unparseable markup values" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Markup", target: :markup_percentage}
      ]

      plan = Mapper.build_import_plan(mappings, [["Item", "abc"]])
      assert plan.stats.invalid == 1
      assert [{1, {:invalid_markup, "abc"}}] = plan.errors
    end

    test "extracts unique manufacturer names" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Maker", target: :manufacturer}
      ]

      rows = [
        ["A", "Blum"],
        ["B", "Hettich"],
        ["C", "Blum"],
        # Trimmed and de-duplicated
        ["D", "  Blum  "]
      ]

      plan = Mapper.build_import_plan(mappings, rows)
      assert plan.manufacturers_to_create == ["Blum", "Hettich"]
      # The per-item placeholder is set so the executor can resolve later
      [item | _] = plan.items
      assert item[:_manufacturer_name] == "Blum"
    end

    test "extracts unique supplier names" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Source", target: :supplier}
      ]

      plan =
        Mapper.build_import_plan(mappings, [
          ["A", "Acme"],
          ["B", "Globex"],
          ["C", ""]
        ])

      assert plan.suppliers_to_create == ["Acme", "Globex"]

      [a, _b, c] = plan.items
      assert a[:_supplier_name] == "Acme"
      # Blank cells leave no placeholder so the row gets no supplier link.
      refute Map.has_key?(c, :_supplier_name)
    end
  end

  describe "unique_column_values/2" do
    test "returns sorted unique values" do
      rows = [["a", "TK"], ["b", "KMPL"], ["c", "TK"], ["d", "M2"]]
      assert Mapper.unique_column_values(rows, 1) == ["KMPL", "M2", "TK"]
    end

    test "excludes empty values" do
      rows = [["a", "TK"], ["b", ""], ["c", "TK"]]
      assert Mapper.unique_column_values(rows, 1) == ["TK"]
    end
  end

  describe "available_targets/0" do
    test "includes all expected targets" do
      targets = Mapper.available_targets()
      target_atoms = Enum.map(targets, fn {t, _} -> t end)

      assert :skip in target_atoms
      assert :name in target_atoms
      assert :sku in target_atoms
      assert :base_price in target_atoms
      assert :markup_percentage in target_atoms
      assert :unit in target_atoms
      assert :category in target_atoms
    end
  end

  describe "item_matches_existing?/3 (category column)" do
    # Column mode: the row's cell names its category; the executor's lookup
    # resolves it. Without the lookup every row was compared against "no
    # category", so a re-import was never flagged.
    defp existing_in(category_uuid),
      do: %{
        name: "Bolt",
        sku: nil,
        base_price: nil,
        markup_percentage: nil,
        unit: "piece",
        category_uuid: category_uuid,
        data: %{}
      }

    test "a row matches the item in the category its cell names" do
      cat = Ecto.UUID.generate()
      row = %{name: "Bolt", _category_name: "Hardware"}

      assert Mapper.item_matches_existing?(row, existing_in(cat),
               category_lookup: %{"Hardware" => cat}
             )
    end

    test "a row naming a category no one has yet is not a duplicate" do
      row = %{name: "Bolt", _category_name: "New shelf"}
      refute Mapper.item_matches_existing?(row, existing_in(nil), category_lookup: %{})
    end

    test "a row naming one category does not match the same item in another" do
      row = %{name: "Bolt", _category_name: "Hardware"}

      refute Mapper.item_matches_existing?(row, existing_in(nil),
               category_lookup: %{"Hardware" => Ecto.UUID.generate()}
             )
    end

    test "a blank cell means uncategorized" do
      row = %{name: "Bolt", _category_name: ""}
      assert Mapper.item_matches_existing?(row, existing_in(nil), category_lookup: %{})
    end
  end

  describe "item_matches_existing?/3 (markup)" do
    test "items differ when one has an override and the other inherits" do
      import_item = %{
        name: "X",
        base_price: Decimal.new("100"),
        markup_percentage: Decimal.new("50")
      }

      existing = %{
        name: "X",
        sku: nil,
        base_price: Decimal.new("100"),
        markup_percentage: nil,
        unit: "piece",
        category_uuid: nil,
        data: %{}
      }

      refute Mapper.item_matches_existing?(import_item, existing)
    end

    test "items match when both inherit" do
      import_item = %{name: "X", base_price: Decimal.new("100")}

      existing = %{
        name: "X",
        sku: nil,
        base_price: Decimal.new("100"),
        markup_percentage: nil,
        unit: "piece",
        category_uuid: nil,
        data: %{}
      }

      assert Mapper.item_matches_existing?(import_item, existing)
    end

    test "items match when both override to the same value" do
      import_item = %{
        name: "X",
        base_price: Decimal.new("100"),
        markup_percentage: Decimal.new("25")
      }

      existing = %{
        name: "X",
        sku: nil,
        base_price: Decimal.new("100"),
        markup_percentage: Decimal.new("25"),
        unit: "piece",
        category_uuid: nil,
        data: %{}
      }

      assert Mapper.item_matches_existing?(import_item, existing)
    end
  end

  describe "item type" do
    test "normalize_item_type/1 maps the goods and service aliases, case-insensitively" do
      for raw <- ["kaup", "Kaup", "товар", "Товар", "goods", " GOODS "] do
        assert Mapper.normalize_item_type(raw) == "goods", "#{inspect(raw)} should be goods"
      end

      for raw <- ["teenus", "Teenus", "услуга", "Услуга", "service", "Service"] do
        assert Mapper.normalize_item_type(raw) == "service", "#{inspect(raw)} should be service"
      end
    end

    test "a blank or unknown value leaves the item as in its catalogue" do
      assert Mapper.normalize_item_type("") == nil
      assert Mapper.normalize_item_type("widget") == nil
      assert Mapper.normalize_item_type(nil) == nil
    end

    test "is an import target" do
      assert {:item_type, "Item type"} in Mapper.available_targets()
    end

    test "headers are detected without stealing the unit column" do
      mappings = Mapper.auto_detect_mappings(["Name", "Item type", "Unit type"])
      assert Enum.find(mappings, &(&1.header == "Item type")).target == :item_type
      assert Enum.find(mappings, &(&1.header == "Unit type")).target == :unit

      [liik] = Mapper.auto_detect_mappings(["Liik"])
      assert liik.target == :item_type
    end

    test "build_import_plan/2 carries the normalized type, and none for a blank cell" do
      mappings = [
        %{column_index: 0, header: "Name", target: :name},
        %{column_index: 1, header: "Liik", target: :item_type}
      ]

      plan = Mapper.build_import_plan(mappings, [["Transport", "Teenus"], ["Panel", ""]])
      [transport, panel] = plan.items

      assert transport.item_type == "service"
      refute Map.has_key?(panel, :item_type)
    end
  end

  describe "item_matches_existing?/3 (item type)" do
    defp existing_item(item_type) do
      %{
        name: "Transport",
        sku: nil,
        base_price: nil,
        markup_percentage: nil,
        unit: "piece",
        item_type: item_type,
        category_uuid: nil,
        data: %{}
      }
    end

    test "a row naming another type than the item's own is not a duplicate" do
      refute Mapper.item_matches_existing?(
               %{name: "Transport", item_type: "service"},
               existing_item("goods")
             )

      assert Mapper.item_matches_existing?(
               %{name: "Transport", item_type: "service"},
               existing_item("service")
             )
    end

    test "an inheriting item is compared by its catalogue's type" do
      row = %{name: "Transport", item_type: "service"}

      assert Mapper.item_matches_existing?(row, existing_item(nil),
               catalogue_item_type: "service"
             )

      refute Mapper.item_matches_existing?(row, existing_item(nil), catalogue_item_type: "goods")
      # No catalogue type given: the item reads as goods.
      refute Mapper.item_matches_existing?(row, existing_item(nil))
    end

    test "a row without a type matches whatever type the item has" do
      for type <- [nil, "goods", "service"] do
        assert Mapper.item_matches_existing?(%{name: "Transport"}, existing_item(type))
      end
    end
  end
end
