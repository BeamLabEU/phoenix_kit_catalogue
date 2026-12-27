defmodule PhoenixKitCatalogue.Import.Mapper do
  @moduledoc """
  Maps file columns to catalogue fields and transforms row data into
  validated item attribute maps ready for insertion.
  """

  alias PhoenixKit.Utils.Multilang
  alias PhoenixKitCatalogue.Import.DependencyCell
  alias PhoenixKitCatalogue.Schemas.Item

  @type target ::
          :name
          | :description
          | :sku
          | :base_price
          | :markup_percentage
          | :unit
          | :item_type
          | :ai_notes
          | :dependencies
          | :category
          | :manufacturer
          | :supplier
          | :length_mm
          | :width_mm
          | :thickness_mm
          | :pack_size
          | :supplier_sku
          | :supplier_cost
          | :supplier_currency
          | :supplier_cost_unit
          | :supplier_pack_size
          | :skip
          | {:data, String.t()}

  @type column_mapping :: %{
          column_index: non_neg_integer(),
          header: String.t(),
          target: target()
        }

  @type import_plan :: %{
          items: [map()],
          categories_to_create: [String.t()],
          manufacturers_to_create: [String.t()],
          suppliers_to_create: [String.t()],
          custom_fields: [String.t()],
          errors: [{non_neg_integer(), String.t()}],
          stats: %{total: non_neg_integer(), valid: non_neg_integer(), invalid: non_neg_integer()}
        }

  @unit_aliases %{
    "tk" => "piece",
    "piece" => "piece",
    "pcs" => "piece",
    "pc" => "piece",
    "stk" => "piece",
    "шт" => "piece",
    "шт." => "piece",
    "kmpl" => "set",
    "komplekt" => "set",
    "комплект" => "set",
    "компл." => "set",
    "kpl" => "set",
    "set" => "set",
    "kit" => "set",
    "paar" => "pair",
    "пара" => "pair",
    "pair" => "pair",
    "leht" => "sheet",
    "лист" => "sheet",
    "арк." => "sheet",
    "sheet" => "sheet",
    "m2" => "m2",
    "m²" => "m2",
    "м²" => "m2",
    "м2" => "m2",
    "sqm" => "m2",
    "m" => "running_meter",
    "jm" => "running_meter",
    "пог.м" => "running_meter",
    "пог. м" => "running_meter",
    "cbm" => "m3",
    "rm" => "running_meter",
    "lm" => "running_meter",
    "running_meter" => "running_meter",
    "h" => "hour",
    "tund" => "hour",
    "tundi" => "hour",
    "ч" => "hour",
    "час" => "hour",
    # The code itself. Export writes "hour", and an unknown label becomes
    # "piece" — a re-import would otherwise turn every hour into a piece.
    "hour" => "hour",
    "std." => "hour",
    # The plural and written-out forms, as the newer time units below have
    # them. "год." with its full stop is the Ukrainian hour; the bare "год"
    # is the Russian year here and the hour only under the Ukrainian locale
    # (see `aliased_unit/2`).
    "hours" => "hour",
    "tunnid" => "hour",
    "часа" => "hour",
    "часов" => "hour",
    "stunde" => "hour",
    "stunden" => "hour",
    "heure" => "hour",
    "heures" => "hour",
    "год." => "hour",
    "година" => "hour",
    "години" => "hour",
    "годин" => "hour",
    # Time units. The codes and their labels in every locale the module
    # ships, so an exported "day"/"päev"/"Wo." comes back as itself, plus
    # the common plural and abbreviated forms a supplier's sheet uses
    # ("päeva", "Tage", "jours", "дней", "d"). "mois" is singular and
    # plural alike.
    "day" => "day",
    "дни" => "day",
    "дні" => "day",
    "d" => "day",
    "päeva" => "day",
    "päevad" => "day",
    "дней" => "day",
    "дня" => "day",
    "tage" => "day",
    "jours" => "day",
    "днів" => "day",
    "days" => "day",
    "päev" => "day",
    "день" => "day",
    "сутки" => "day",
    "tag" => "day",
    "jour" => "day",
    "week" => "week",
    "недели" => "week",
    "тижні" => "week",
    "nädalat" => "week",
    "недель" => "week",
    "wochen" => "week",
    "semaines" => "week",
    "тижнів" => "week",
    "weeks" => "week",
    "wk" => "week",
    "näd" => "week",
    "nädal" => "week",
    "нед." => "week",
    "неделя" => "week",
    "wo." => "week",
    "woche" => "week",
    "sem." => "week",
    "semaine" => "week",
    "тиж." => "week",
    "тиждень" => "week",
    "month" => "month",
    "месяца" => "month",
    "місяці" => "month",
    "kuud" => "month",
    "месяцев" => "month",
    "monate" => "month",
    "місяців" => "month",
    "months" => "month",
    "mo" => "month",
    "kuu" => "month",
    "мес." => "month",
    "месяц" => "month",
    "mon." => "month",
    "monat" => "month",
    "mois" => "month",
    "міс." => "month",
    "місяць" => "month",
    "year" => "year",
    "года" => "year",
    "год" => "year",
    "роки" => "year",
    "aastat" => "year",
    "лет" => "year",
    "jahre" => "year",
    "ans" => "year",
    "років" => "year",
    "years" => "year",
    "yr" => "year",
    "aasta" => "year",
    "г." => "year",
    "jahr" => "year",
    "an" => "year",
    "année" => "year",
    "années" => "year",
    "рік" => "year",
    "teenus" => "service",
    "усл" => "service",
    "усл." => "service",
    "услуга" => "service",
    "послуга" => "service",
    "service" => "service",
    "leistung" => "service",
    "prestation" => "service",
    "väljasõit" => "visit",
    "выезд" => "visit",
    "виїзд" => "visit",
    "visit" => "visit",
    "anfahrt" => "visit",
    "déplacement" => "visit",
    "km" => "km",
    "км" => "km",
    "pakk" => "pack",
    "pk" => "pack",
    "уп" => "pack",
    "уп." => "pack",
    "упак" => "pack",
    "упаковка" => "pack",
    "pack" => "pack",
    "pkg." => "pack",
    "paquet" => "pack",
    "rull" => "roll",
    "рулон" => "roll",
    "рул." => "roll",
    "roll" => "roll",
    "rolle" => "roll",
    "rouleau" => "roll",
    "kg" => "kg",
    "кг" => "kg",
    "l" => "litre",
    "liiter" => "litre",
    "л" => "litre",
    "литр" => "litre",
    "litre" => "litre",
    "liter" => "litre",
    "m3" => "m3",
    "m³" => "m3",
    "м3" => "m3",
    "м³" => "m3",
    "kuupmeeter" => "m3"
  }

  # Item-type cell values. Anything else (and a blank cell) leaves the item
  # without a type of its own — as in the catalogue.
  @item_type_aliases %{
    "goods" => "goods",
    "kaup" => "goods",
    "товар" => "goods",
    "service" => "service",
    "teenus" => "service",
    "услуга" => "service"
  }

  @header_patterns %{
    sku: ~w(sku artikkel article code kood nr number art artikelnr item_code product_code),
    name: ~w(name nimi nimetus kirjeldus description bezeichnung toode product),
    base_price: ~w(price hind preis cost maksumus kulu base_price baseprice),
    markup_percentage:
      ~w(markup margin naceenka juurdehindlus aufschlag markup_percentage markup_percent markup%),
    unit: ~w(unit uhik einheit masseinheit measure uom),
    # Specific on purpose: headers are matched by substring, so a bare
    # "type" would claim "Unit type" before :unit is tried.
    item_type: ["item_type", "item type", "itemtype", "liik"],
    ai_notes: ["ai_notes", "ai notes", "notes for ai"],
    dependencies: ["dependencies", "dependency", "soltuvused"],
    manufacturer:
      ~w(manufacturer hersteller tootja brand bra_nd vendor maker producer firma manufacturer_name),
    supplier: ~w(supplier tarnija lieferant distributor reseller wholesaler supplier_name)
  }

  # Headers that name a target exactly (after `normalize_header/1`). Tried
  # before the substring patterns above, which cannot tell "Supplier cost"
  # from the base price ("cost") or "Supplier SKU" from the item's ("sku").
  # The export's own JSON keys are all here, so a round trip maps itself.
  @exact_headers %{
    "length_mm" => :length_mm,
    "length mm" => :length_mm,
    "length" => :length_mm,
    "pikkus" => :length_mm,
    "pikkus mm" => :length_mm,
    "width_mm" => :width_mm,
    "width mm" => :width_mm,
    "width" => :width_mm,
    "laius" => :width_mm,
    "laius mm" => :width_mm,
    "thickness_mm" => :thickness_mm,
    "thickness mm" => :thickness_mm,
    "thickness" => :thickness_mm,
    "paksus" => :thickness_mm,
    "paksus mm" => :thickness_mm,
    "pack_size" => :pack_size,
    "pack size" => :pack_size,
    "supplier_sku" => :supplier_sku,
    "supplier sku" => :supplier_sku,
    "supplier code" => :supplier_sku,
    "supplier article" => :supplier_sku,
    # Only the export's own key: "Supplier price" or "Unit cost" in a price
    # list may be the item's own price, so those keep whatever the patterns
    # propose and the operator picks the supplier cost by hand.
    "supplier_cost" => :supplier_cost,
    "supplier_currency" => :supplier_currency,
    "supplier currency" => :supplier_currency,
    "supplier_cost_unit" => :supplier_cost_unit,
    "supplier cost unit" => :supplier_cost_unit,
    "cost unit" => :supplier_cost_unit,
    "cost_unit" => :supplier_cost_unit,
    "supplier_pack_size" => :supplier_pack_size,
    "supplier pack size" => :supplier_pack_size,
    "supplier pack" => :supplier_pack_size
  }

  # The supplier-row values a file can carry, by target, and where each
  # lands on `ItemSupplierInfo`.
  @supplier_terms %{
    supplier_sku: "supplier_sku",
    supplier_cost: "unit_cost",
    supplier_currency: "currency",
    supplier_cost_unit: "cost_unit",
    supplier_pack_size: "pack_size"
  }

  # ── Public API ────────────────────────────────────────────────

  @doc """
  Returns available mapping targets with display labels.
  """
  @spec available_targets() :: [{target(), String.t()}]
  def available_targets do
    [
      {:skip, "— Skip —"},
      {:name, "Item name"},
      {:description, "Description"},
      {:sku, "Article code"},
      {:base_price, "Base price"},
      {:markup_percentage, "Markup override (%)"},
      {:unit, "Unit of measure"},
      {:item_type, "Item type"},
      {:ai_notes, "Notes for AI"},
      {:dependencies, "Dependencies"},
      {:category, "Create categories"},
      {:manufacturer, "Manufacturer"},
      {:supplier, "Supplier"},
      {:length_mm, "Length (mm)"},
      {:width_mm, "Width (mm)"},
      {:thickness_mm, "Thickness (mm)"},
      {:pack_size, "Pack size"},
      {:supplier_sku, "Supplier SKU"},
      {:supplier_cost, "Supplier cost"},
      {:supplier_currency, "Supplier currency"},
      {:supplier_cost_unit, "Supplier cost is per"},
      {:supplier_pack_size, "Supplier's pack size"}
    ]
  end

  @doc """
  Auto-detects column mappings by matching headers against known patterns.
  Uses score-based matching — normalizes headers (lowercase, strip diacritics/whitespace).
  """
  @spec auto_detect_mappings([String.t()]) :: [column_mapping()]
  def auto_detect_mappings(headers) do
    used_targets = MapSet.new()

    {mappings, _used} =
      headers
      |> Enum.with_index()
      |> Enum.map_reduce(used_targets, fn {header, idx}, used ->
        target = detect_target(header, used)
        mapping = %{column_index: idx, header: header, target: target}
        new_used = if target != :skip, do: MapSet.put(used, target), else: used
        {mapping, new_used}
      end)

    mappings
  end

  @doc """
  Builds an import plan from column mappings and parsed rows.

  Validates all rows, normalizes units and prices, collects errors.
  The `unit_map` option allows custom unit value mappings from the UI;
  `language` is the import's language, which decides the labels two
  languages read differently (see `normalize_unit/3`).
  """
  @spec build_import_plan([column_mapping()], [[String.t()]], keyword()) :: import_plan()
  def build_import_plan(mappings, rows, opts \\ []) do
    units = %{map: Keyword.get(opts, :unit_map, %{}), language: Keyword.get(opts, :language)}
    custom_fields = extract_custom_fields(mappings)

    {items, errors} =
      rows
      |> Enum.with_index(1)
      |> Enum.reduce({[], []}, fn {row, row_idx}, {items_acc, errors_acc} ->
        case build_item_attrs(mappings, row, units) do
          # The source row travels with the item, so a later report (the
          # dependency links) names the file's row, not the plan's index.
          {:ok, attrs} ->
            {[Map.put(attrs, :_row, row_idx) | items_acc], errors_acc}

          {:error, reason} ->
            {items_acc, [{row_idx, reason} | errors_acc]}
        end
      end)

    items = Enum.reverse(items)
    errors = Enum.reverse(errors)

    %{
      items: items,
      categories_to_create: unique_column_names(mappings, rows, :category),
      manufacturers_to_create: unique_column_names(mappings, rows, :manufacturer),
      suppliers_to_create: unique_column_names(mappings, rows, :supplier),
      custom_fields: custom_fields,
      errors: errors,
      stats: %{
        total: length(rows),
        valid: length(items),
        invalid: length(errors)
      }
    }
  end

  # Pulls every distinct, non-blank value from the column mapped to
  # `target`. Used to compute `categories_to_create`,
  # `manufacturers_to_create`, and `suppliers_to_create` for the
  # executor's get-or-create phases.
  defp unique_column_names(mappings, rows, target) do
    case Enum.find(mappings, fn m -> m.target == target end) do
      nil ->
        []

      %{column_index: idx} ->
        rows
        |> Enum.map(fn row -> row |> Enum.at(idx, "") |> String.trim() end)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq()
        |> Enum.sort()
    end
  end

  @doc """
  Extracts unique values from a specific column across all rows.
  Useful for showing unit mapping UI or category preview.
  """
  @spec unique_column_values([[String.t()]], non_neg_integer()) :: [String.t()]
  def unique_column_values(rows, column_index) do
    rows
    |> Enum.map(fn row -> Enum.at(row, column_index, "") end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  Checks for duplicate rows within the import file.
  Returns the count of rows that are exact duplicates of another row.
  """
  @spec detect_file_duplicates([[String.t()]]) :: non_neg_integer()
  def detect_file_duplicates(rows) do
    total = length(rows)
    unique = rows |> Enum.uniq() |> length()
    total - unique
  end

  @doc """
  Checks how many items from the import plan already exist in the catalogue
  with identical field values, category, and language.

  ## Options

    * `:category_uuid` — the target category UUID (nil = uncategorized)
    * `:category_lookup` — category-column mode: the executor's
      `name => uuid` lookup (`Executor.category_lookup/3`). Each row is then
      compared under the category its cell names: a blank cell means
      uncategorized, a name no category has yet can't be a duplicate.
      Overrides `:category_uuid`.
    * `:language` — the import language code (nil = no multilang)
    * `:catalogue_item_type` — the catalogue's item type, which its inheriting
      items read as (see `item_matches_existing?/3`); read from the catalogue
      when not given
  """
  @spec detect_existing_duplicates(import_plan(), String.t(), keyword()) :: non_neg_integer()
  def detect_existing_duplicates(plan, catalogue_uuid, opts \\ []) do
    category_uuid = Keyword.get(opts, :category_uuid)
    category_lookup = Keyword.get(opts, :category_lookup)
    language = Keyword.get(opts, :language)

    import Ecto.Query

    # A match requires name equality (`name_matches?/2`), so only items
    # whose name appears in the import plan can possibly match. Narrowing
    # the query by those names keeps this off the "load the whole
    # catalogue into memory" path for large catalogues — we fetch at most
    # the rows that share a name with the import.
    import_names =
      plan.items
      |> Enum.map(& &1[:name])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    existing_items =
      if import_names == [] do
        []
      else
        PhoenixKitCatalogue.Schemas.Item
        |> where([i], i.catalogue_uuid == ^catalogue_uuid and i.status != "deleted")
        |> where([i], i.name in ^import_names)
        |> PhoenixKit.RepoHelper.repo().all()
      end

    catalogue_type =
      if existing_items == [] do
        nil
      else
        Keyword.get_lazy(opts, :catalogue_item_type, fn ->
          PhoenixKitCatalogue.Schemas.Catalogue
          |> where([c], c.uuid == ^catalogue_uuid)
          |> select([c], c.item_type)
          |> PhoenixKit.RepoHelper.repo().one()
        end)
      end

    Enum.count(plan.items, fn import_item ->
      category = row_category(import_item, category_uuid, category_lookup)

      Enum.any?(existing_items, fn existing ->
        fields_match?(import_item, existing, category, language, catalogue_type)
      end)
    end)
  end

  @doc """
  Checks if an import item matches an existing item on all mapped fields,
  including category and language.

  The item type counts only when the row names one: it must then equal the
  existing item's effective type — its own `item_type`, else
  `:catalogue_item_type`, else goods. A row without a type (no column, a
  blank or unknown cell) matches whatever type the item has, so re-importing
  a price list still skips items whose type was set by hand.

  ## Options

    * `:category_uuid` — the target category UUID (nil = uncategorized)
    * `:category_lookup` — category-column mode, as in
      `detect_existing_duplicates/3`
    * `:language` — the import language code (nil = no multilang)
    * `:catalogue_item_type` — the item type of the catalogue the existing
      item belongs to (nil = goods)
  """
  @spec item_matches_existing?(map(), map(), keyword()) :: boolean()
  def item_matches_existing?(import_item, existing, opts \\ []) do
    category =
      row_category(
        import_item,
        Keyword.get(opts, :category_uuid),
        Keyword.get(opts, :category_lookup)
      )

    language = Keyword.get(opts, :language)
    catalogue_type = Keyword.get(opts, :catalogue_item_type)
    fields_match?(import_item, existing, category, language, catalogue_type)
  end

  # The category a row lands in: the fixed one, or in column mode the one
  # its cell names (the executor resolves it the same way). `:unknown` — a
  # name no category has yet — matches no existing item.
  defp row_category(_import_item, category_uuid, nil), do: category_uuid

  defp row_category(import_item, _category_uuid, lookup) when is_map(lookup) do
    case import_item[:_category_name] do
      name when name in [nil, ""] -> nil
      name -> Map.get(lookup, name, :unknown)
    end
  end

  defp fields_match?(import_item, existing, category_uuid, language, catalogue_type) do
    name_matches?(import_item, existing) and
      sku_matches?(import_item, existing) and
      price_matches?(import_item, existing) and
      markup_matches?(import_item, existing) and
      unit_matches?(import_item, existing) and
      sizes_match?(import_item, existing) and
      item_type_matches?(import_item, existing, catalogue_type) and
      category_matches?(existing, category_uuid) and
      language_matches?(import_item, existing, language)
  end

  defp name_matches?(import_item, existing), do: import_item[:name] == existing.name

  defp sku_matches?(import_item, existing),
    do: normalize_blank(import_item[:sku]) == normalize_blank(existing.sku)

  defp unit_matches?(import_item, existing),
    do: (import_item[:unit] || "piece") == (existing.unit || "piece")

  # A row with no size column matches whatever size the item has; a row
  # that names one only matches an item of that size, so "Birch plywood
  # 18 mm" is not skipped as a duplicate of the 12 mm one.
  defp sizes_match?(import_item, existing) do
    Enum.all?([:length_mm, :width_mm, :thickness_mm, :pack_size], fn field ->
      case {Map.get(import_item, field), Map.get(existing, field)} do
        {nil, _} -> true
        {_, nil} -> false
        {a, b} -> Decimal.equal?(a, b)
      end
    end)
  end

  defp price_matches?(import_item, existing) do
    case {import_item[:base_price], existing.base_price} do
      {nil, nil} -> true
      {nil, _} -> false
      {_, nil} -> false
      {a, b} -> Decimal.equal?(a, b)
    end
  end

  # Two items match only when they share the same markup posture: both
  # inheriting from the catalogue (`nil`/`nil`), both overriding to the
  # same value, or one overriding while the other doesn't (different).
  # Without this, importing a price-list of overrides would silently
  # collapse onto inheritance-only existing rows.
  defp markup_matches?(import_item, existing) do
    case {import_item[:markup_percentage], existing.markup_percentage} do
      {nil, nil} -> true
      {nil, _} -> false
      {_, nil} -> false
      {a, b} -> Decimal.equal?(a, b)
    end
  end

  defp item_type_matches?(%{item_type: type}, existing, catalogue_type) when is_binary(type),
    do: (Map.get(existing, :item_type) || catalogue_type || "goods") == type

  defp item_type_matches?(_import_item, _existing, _catalogue_type), do: true

  defp category_matches?(_existing, :unknown), do: false
  defp category_matches?(existing, nil), do: is_nil(existing.category_uuid)
  defp category_matches?(existing, uuid), do: existing.category_uuid == uuid

  defp language_matches?(_import_item, _existing, nil), do: true

  defp language_matches?(import_item, existing, lang) do
    existing_data = existing.data || %{}
    lang_data = Multilang.get_language_data(existing_data, lang)
    import_item[:name] == lang_data["_name"]
  end

  defp normalize_blank(nil), do: nil
  defp normalize_blank(""), do: nil
  defp normalize_blank(v), do: v

  # NFC first: a sheet exported in decomposed form ("a" + U+0308, as some
  # macOS and Excel exports write "ä") must meet the composed alias keys.
  defp unit_key(value), do: value |> String.normalize(:nfc) |> String.trim() |> String.downcase()

  # Older Ukrainian exports used the same spelling as the Russian year.
  # Only this label needs a locale lookup. Translating every unit for every
  # row is expensive on large materials lists. The locale is the import's
  # language when one is given, else the process locale (the admin's UI).
  defp aliased_unit(key, language \\ nil)

  defp aliased_unit("год" = key, language) do
    if unit_key(hour_label(language)) == key, do: "hour", else: @unit_aliases[key]
  end

  defp aliased_unit(key, _language), do: Map.get(@unit_aliases, key)

  defp hour_label(nil), do: Item.unit_label("hour")

  # A content-language code may be a dialect ("uk-UA") the backend has no
  # directory for; fall back to its base language, as `Browse` does.
  defp hour_label(language) when is_binary(language) do
    known = Gettext.known_locales(PhoenixKitCatalogue.Gettext)
    base = language |> String.split("-") |> hd()
    locale = if language in known, do: language, else: base

    Gettext.with_locale(PhoenixKitCatalogue.Gettext, locale, fn -> Item.unit_label("hour") end)
  end

  defp hour_label(_language), do: hour_label(nil)

  @doc """
  Checks the user-provided unit map first, then the aliases and labels
  from all shipped languages. A bare `"год"` means an hour in Ukrainian
  and a year in other locales: the `:language` option (the import's
  language) decides, else the current Gettext locale. Unknown values
  default to `"piece"`.
  """
  @spec normalize_unit(String.t(), map(), keyword()) :: String.t()
  def normalize_unit(value, unit_map \\ %{}, opts \\ []) do
    normalized = unit_key(value)

    cond do
      Map.has_key?(unit_map, value) -> unit_map[value]
      Map.has_key?(unit_map, normalized) -> unit_map[normalized]
      true -> aliased_unit(normalized, opts[:language]) || "piece"
    end
  end

  @doc """
  Normalizes an item-type cell (`kaup`/`товар`/`goods` → `"goods"`,
  `teenus`/`услуга`/`service` → `"service"`, case-insensitive). A blank or
  unknown value is `nil` — the item keeps its catalogue's type.
  """
  @spec normalize_item_type(String.t() | nil) :: String.t() | nil
  def normalize_item_type(value) when is_binary(value),
    do: Map.get(@item_type_aliases, value |> String.trim() |> String.downcase())

  def normalize_item_type(_), do: nil

  @doc """
  Resolves a PRO100 unit label to a canonical unit, or `:unknown` if it has no
  mapping. Unlike `normalize_unit/2`, never coerces unknown labels to "piece"
  — a label with no alias must surface in the report.
  """
  @spec resolve_pro100_unit(String.t() | nil) :: {:ok, String.t()} | :unknown
  def resolve_pro100_unit(label) when is_binary(label) do
    case aliased_unit(unit_key(label)) do
      nil -> :unknown
      unit -> {:ok, unit}
    end
  end

  def resolve_pro100_unit(_), do: :unknown

  @doc """
  Normalizes a price string to a Decimal.
  Handles comma-as-decimal ("4,88"), currency symbols, whitespace.
  """
  @spec normalize_price(String.t()) :: {:ok, Decimal.t()} | :error
  def normalize_price(value) do
    cleaned =
      value
      |> String.trim()
      |> String.replace(~r/[€$£\s]/, "")

    # Decide which separator is the decimal point. When both `.` and `,`
    # appear, the one that occurs LAST is the decimal separator and the
    # other is the thousands grouping — this handles both the US/UK
    # "1,234.56" and the European "1.234,56" conventions. A lone comma
    # is always treated as the decimal separator ("4,88" -> "4.88").
    cleaned =
      cond do
        String.contains?(cleaned, ".") and String.contains?(cleaned, ",") ->
          if last_index(cleaned, ",") > last_index(cleaned, ".") do
            # European: dot groups thousands, comma is decimal.
            cleaned |> String.replace(".", "") |> String.replace(",", ".")
          else
            # US/UK: comma groups thousands, dot is decimal.
            String.replace(cleaned, ",", "")
          end

        String.contains?(cleaned, ",") ->
          # Only comma: it's the decimal separator
          String.replace(cleaned, ",", ".")

        true ->
          cleaned
      end

    # `coef` is an integer only for a finite number: "NaN" and "Inf" parse
    # too, and comparing a NaN raises.
    case Decimal.parse(cleaned) do
      {%Decimal{coef: coef} = decimal, ""} when is_integer(coef) ->
        if Decimal.compare(decimal, Decimal.new(0)) in [:gt, :eq] do
          {:ok, decimal}
        else
          :error
        end

      _ ->
        :error
    end
  end

  # ── Private ───────────────────────────────────────────────────

  # A price that also fits the item's column: one with too many integer
  # digits is a row error, not a write that stops the import.
  defp column_price(value, field) do
    with {:ok, decimal} <- normalize_price(value),
         true <- Item.fits_column?(field, decimal) do
      {:ok, decimal}
    else
      _ -> :error
    end
  end

  # Last byte offset of `needle` in `string`, or -1 when absent.
  defp last_index(string, needle) do
    case :binary.matches(string, needle) do
      [] -> -1
      matches -> matches |> List.last() |> elem(0)
    end
  end

  defp detect_target(header, used_targets) do
    normalized = normalize_header(header)

    case Map.get(@exact_headers, normalized) do
      nil -> detect_by_pattern(normalized, used_targets)
      target -> if MapSet.member?(used_targets, target), do: :skip, else: target
    end
  end

  defp detect_by_pattern(normalized, used_targets) do
    match =
      Enum.find(@header_patterns, fn {target, patterns} ->
        target not in MapSet.to_list(used_targets) and
          Enum.any?(patterns, fn pattern ->
            String.contains?(normalized, pattern)
          end)
      end)

    case match do
      {target, _patterns} -> target
      nil -> :skip
    end
  end

  defp normalize_header(header) do
    header
    |> String.downcase()
    |> strip_diacritics()
    |> String.replace(~r/[^a-z0-9\s_]/, "")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  @diacritics_regex ~r/\p{Mn}/u

  defp strip_diacritics(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(@diacritics_regex, "")
    # Handle specific characters not decomposed by NFD
    |> String.replace("ö", "o")
    |> String.replace("ü", "u")
    |> String.replace("ä", "a")
    |> String.replace("õ", "o")
    |> String.replace("ø", "o")
    |> String.replace("ß", "ss")
  end

  # `units` is `%{map: unit_map, language: import_language_or_nil}`.
  defp build_item_attrs(mappings, row, units) do
    attrs =
      Enum.reduce(mappings, %{}, fn mapping, acc ->
        value = Enum.at(row, mapping.column_index, "")
        apply_mapping(acc, mapping.target, value, units)
      end)

    validate_item_attrs(attrs)
  end

  defp apply_mapping(acc, :skip, _value, _units), do: acc
  defp apply_mapping(acc, :name, value, _units), do: Map.put(acc, :name, String.trim(value))

  defp apply_mapping(acc, :description, value, _units),
    do: Map.put(acc, :description, String.trim(value))

  defp apply_mapping(acc, :sku, value, _units), do: Map.put(acc, :sku, String.trim(value))

  # A blank price cell is a row without a price (price on request), as a
  # blank markup is one without an override; the column is nullable.
  defp apply_mapping(acc, :base_price, value, _units) do
    if String.trim(value) == "" do
      acc
    else
      case column_price(value, :base_price) do
        {:ok, decimal} -> Map.put(acc, :base_price, decimal)
        :error -> Map.put(acc, :_price_error, value)
      end
    end
  end

  # A blank cell in the markup column means "no override" — the item
  # inherits the catalogue's markup. Any non-blank value must be a valid
  # non-negative number; otherwise the row is rejected so a typo in one
  # cell doesn't silently fall back to the catalogue default and confuse
  # the user about why their override didn't take effect.
  defp apply_mapping(acc, :markup_percentage, value, _units) do
    case String.trim(value) do
      "" ->
        acc

      trimmed ->
        case column_price(trimmed, :markup_percentage) do
          {:ok, decimal} -> Map.put(acc, :markup_percentage, decimal)
          :error -> Map.put(acc, :_markup_error, trimmed)
        end
    end
  end

  defp apply_mapping(acc, :unit, value, units) do
    normalized = normalize_unit(value, units.map, language: units.language)
    data = Map.get(acc, :data, %{})

    acc
    |> Map.put(:unit, normalized)
    |> Map.put(:data, Map.put(data, "original_unit", String.trim(value)))
  end

  defp apply_mapping(acc, :item_type, value, _units) do
    case normalize_item_type(value) do
      nil -> acc
      type -> Map.put(acc, :item_type, type)
    end
  end

  defp apply_mapping(acc, :ai_notes, value, _units) do
    case String.trim(value) do
      "" -> acc
      notes -> Map.put(acc, :ai_notes, notes)
    end
  end

  # Read here, resolved after the rows exist (`Import.Executor`), so an
  # item may depend on another row of the same file. An unreadable cell
  # rejects the row, like an unreadable price.
  defp apply_mapping(acc, :dependencies, value, _units) do
    case DependencyCell.parse(value) do
      {:ok, []} -> acc
      {:ok, refs} -> Map.put(acc, :_dependencies, refs)
      {:error, entry} -> Map.put(acc, :_dependencies_error, entry)
    end
  end

  defp apply_mapping(acc, :category, value, _units),
    do: Map.put(acc, :_category_name, String.trim(value))

  # Manufacturer / supplier names get the same `_<x>_name` placeholder
  # treatment as `:category` — the executor resolves them to UUIDs (or
  # creates the records) at import time. Blank cells skip the
  # placeholder entirely so the executor knows the row has no
  # manufacturer/supplier and won't try to look one up or link.
  defp apply_mapping(acc, :manufacturer, value, _units) do
    case String.trim(value) do
      "" -> acc
      name -> Map.put(acc, :_manufacturer_name, name)
    end
  end

  defp apply_mapping(acc, :supplier, value, _units) do
    case String.trim(value) do
      "" -> acc
      name -> Map.put(acc, :_supplier_name, name)
    end
  end

  # A size in millimetres. A blank cell is "no size"; anything else must
  # be a number above zero, optionally followed by "mm". A value in another
  # unit ("2,5 m", "120 cm") rejects the row: converting it would be a
  # guess, and a wrong size is multiplied by every sheet sold.
  defp apply_mapping(acc, target, value, _units)
       when target in [:length_mm, :width_mm, :thickness_mm] do
    case String.trim(value) do
      "" ->
        acc

      trimmed ->
        case positive_decimal(String.replace(trimmed, ~r/\s*mm$/iu, ""), target) do
          {:ok, decimal} -> Map.put(acc, target, decimal)
          :error -> Map.put_new(acc, :_dimension_error, trimmed)
        end
    end
  end

  defp apply_mapping(acc, :pack_size, value, _units) do
    case String.trim(value) do
      "" ->
        acc

      trimmed ->
        case positive_decimal(trimmed, :pack_size) do
          {:ok, decimal} -> Map.put(acc, :pack_size, decimal)
          :error -> Map.put_new(acc, :_pack_size_error, trimmed)
        end
    end
  end

  # The supplier row's own values travel together under `:_supplier_terms`
  # and are written with the row the executor attaches to the item.
  defp apply_mapping(acc, target, value, units) when is_map_key(@supplier_terms, target) do
    case String.trim(value) do
      "" -> acc
      trimmed -> put_supplier_term(acc, target, trimmed, units)
    end
  end

  defp apply_mapping(acc, {:data, field_name}, value, _units) do
    data = Map.get(acc, :data, %{})
    Map.put(acc, :data, Map.put(data, field_name, String.trim(value)))
  end

  # The column is `varchar(100)`; a longer code would fail the row's
  # supplier link after the item exists, so it rejects the row up front.
  defp put_supplier_term(acc, :supplier_sku, value, _units) do
    if String.length(value) <= 100,
      do: supplier_term(acc, :supplier_sku, value),
      else: Map.put_new(acc, :_supplier_sku_error, value)
  end

  defp put_supplier_term(acc, :supplier_cost, value, _units) do
    with {:ok, decimal} <- normalize_price(value),
         true <- Item.fits_column?(:unit_cost, decimal) do
      supplier_term(acc, :supplier_cost, decimal)
    else
      _ -> Map.put_new(acc, :_supplier_cost_error, value)
    end
  end

  defp put_supplier_term(acc, :supplier_currency, value, _units) do
    currency = String.upcase(value)

    if currency =~ ~r/^[A-Z]{3}$/,
      do: supplier_term(acc, :supplier_currency, currency),
      else: Map.put_new(acc, :_currency_error, value)
  end

  # Never coerced to "piece" the way an item's unit is: a cost read as per
  # piece when the file said something else is a wrong price.
  defp put_supplier_term(acc, :supplier_cost_unit, value, units) do
    normalized = unit_key(value)

    unit =
      Map.get(units.map, value) || Map.get(units.map, normalized) ||
        aliased_unit(normalized, units.language)

    if unit in Item.allowed_units(),
      do: supplier_term(acc, :supplier_cost_unit, unit),
      else: Map.put_new(acc, :_cost_unit_error, value)
  end

  defp put_supplier_term(acc, :supplier_pack_size, value, _unit_map) do
    case positive_decimal(value, :pack_size) do
      {:ok, decimal} -> supplier_term(acc, :supplier_pack_size, decimal)
      :error -> Map.put_new(acc, :_supplier_pack_size_error, value)
    end
  end

  defp supplier_term(acc, target, value) do
    terms = acc |> Map.get(:_supplier_terms, %{}) |> Map.put(@supplier_terms[target], value)
    Map.put(acc, :_supplier_terms, terms)
  end

  # A plain number above zero, comma or dot decimal — no currency signs
  # and no thousands grouping, which a size never carries — that fits the
  # column it is written to. "1,200" is refused rather than read as 1.2:
  # it is just as likely a thousands-grouped 1200, and a size off by a
  # factor of a thousand is multiplied by every sheet sold.
  defp positive_decimal(value, field) do
    with false <- value =~ ~r/^[1-9]\d{0,2},\d{3}$/,
         {%Decimal{coef: coef} = decimal, ""} when is_integer(coef) <-
           Decimal.parse(String.replace(value, ",", ".")),
         :gt <- Decimal.compare(decimal, 0),
         true <- Item.fits_column?(field, decimal) do
      {:ok, decimal}
    else
      _other -> :error
    end
  end

  @row_errors [
    _price_error: :invalid_price,
    _markup_error: :invalid_markup,
    _dependencies_error: :invalid_dependencies,
    _dimension_error: :invalid_dimension,
    _pack_size_error: :invalid_pack_size,
    _supplier_cost_error: :invalid_supplier_cost,
    _supplier_sku_error: :invalid_supplier_sku,
    _supplier_pack_size_error: :invalid_supplier_pack_size,
    _currency_error: :invalid_currency_code,
    _cost_unit_error: :invalid_cost_unit
  ]

  defp validate_item_attrs(attrs) do
    row_error = Enum.find(@row_errors, fn {key, _reason} -> Map.has_key?(attrs, key) end)

    cond do
      not Map.has_key?(attrs, :name) or attrs[:name] == "" ->
        {:error, :missing_item_name}

      row_error ->
        {key, reason} = row_error
        {:error, {reason, attrs[key]}}

      true ->
        {:ok, attrs}
    end
  end

  defp extract_custom_fields(mappings) do
    mappings
    |> Enum.filter(fn m -> match?({:data, _}, m.target) end)
    |> Enum.map(fn %{target: {:data, name}} -> name end)
  end
end
