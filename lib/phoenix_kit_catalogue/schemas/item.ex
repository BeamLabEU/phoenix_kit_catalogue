defmodule PhoenixKitCatalogue.Schemas.Item do
  @moduledoc """
  Schema for catalogue items — individual products/materials with SKU and pricing.

  V102 added discount + smart-catalogue fields: `discount_percentage` (per-item
  override of the catalogue discount, NULL = inherit), and `default_value` /
  `default_unit` (smart-only fallbacks consumed by `CatalogueRule.effective/2`
  when a rule row leaves either leg NULL). The optional `:catalogue_rules`
  association mirrors the V102 rules table — only populated for items in a
  smart catalogue.

  ## Dimensions (V7)

  `length_mm`, `width_mm` and `thickness_mm` are the item's size in
  millimetres, as exact decimals; each is optional and must be above zero.
  They are **nominal** — 18 mm plywood is 18 even when a sheet measures
  17.6 — and are stored exactly as given: nothing sorts, swaps or compares
  them, and `length_mm` may be smaller than `width_mm`. **Which side is the
  length is the host's to define.** In plywood it is the side the face
  grain runs along, so 2500 × 1250 and 1250 × 2500 are two products with
  the same area and volume.

  `area_m2` and `volume_m3` are the size of one unit, kept by Postgres as
  generated columns so a host can sort by them and sum them in SQL; they
  are read-only here and `nil` until every dimension they need is set.
  `area_m2/1` and `volume_m3/1` compute the same values from the struct,
  for one that is not saved yet. `pack_size` is the nominal number of base
  units (`unit`) in one pack. Conversions between the base unit, m², m³ and
  packs are `PhoenixKitCatalogue.Catalogue.convert/5`.
  """

  use Ecto.Schema
  use PhoenixKit.SchemaPrefix
  import Ecto.Changeset

  alias PhoenixKitCatalogue.Schemas.Catalogue, as: CatalogueSchema

  @type t :: %__MODULE__{}

  @primary_key {:uuid, UUIDv7, autogenerate: true}
  @foreign_key_type UUIDv7

  @statuses ~w(active inactive discontinued deleted)
  @goods_units ~w(piece set pair sheet m2 running_meter pack roll kg litre m3)
  # Time units (hour … year) price a rental or a subscription per period.
  # A month or a year is a calendar period, not a fixed count of days:
  # nothing in this module converts one into another, and a caller that
  # does (a quote spanning 40 days, say) must not assume 30 or 365.
  @service_units ~w(hour day week month year service visit km)
  @units @goods_units ++ @service_units

  # Mirrors the DB CHECK added in V179. Keep the two in step.
  @manufacturer_sources ~w(local crm_company)
  @default_units ~w(percent flat)
  # Mirrors the V4 CHECK. `nil` on an item = as in its catalogue.
  @item_types ~w(goods service)

  # The same constants the V7 generated columns multiply by. A product,
  # never a division, so no digit is lost.
  @mm2_to_m2 Decimal.new("0.000001")
  @mm3_to_m3 Decimal.new("0.000000001")
  # Units that count whole things, so one of them has an area and a volume.
  @countable_units ~w(piece set pair sheet roll)

  # What each numeric column holds — {integer digits, decimal places}:
  # `numeric(10,3)` for a dimension, `numeric(14,4)` for a pack size and
  # for the supplier row's cost and minimum order. Postgres raises on a
  # value with more integer digits and silently rounds one with more
  # decimals, so both are refused before the write.
  @column_digits %{
    length_mm: {7, 3},
    width_mm: {7, 3},
    thickness_mm: {7, 3},
    pack_size: {10, 4},
    unit_cost: {10, 4},
    min_order_qty: {10, 4}
  }

  # Columns where extra decimals are rounded as Postgres rounds them (a
  # price of 4.885 has always been stored as 4.89), so only a value that
  # still has too many integer digits after that rounding is refused:
  # `numeric(12,2)` for the price, `numeric(7,2)` for the markup,
  # `numeric(12,4)` for the default value and for a smart rule's `value`.
  @rounded_column_digits %{
    base_price: {10, 2},
    markup_percentage: {5, 2},
    default_value: {8, 4},
    value: {8, 4}
  }

  @doc "The base units one of which is a thing with a size: `piece`, `set`, `pair`, `sheet`, `roll`."
  @spec countable_units() :: [String.t()]
  def countable_units, do: @countable_units

  @spec allowed_units() :: [String.t()]
  def allowed_units, do: @units

  @doc """
  Unit codes split into `{group_label, codes}` pairs — goods units, then
  service units — for building a grouped `<optgroup>` select
  (`Phoenix.HTML.Form.options_for_select/2` accepts `{label, options}`
  tuples). Every code `allowed_units/0` returns appears exactly once.
  """
  @spec unit_groups() :: [{String.t(), [String.t()]}]
  def unit_groups, do: [{"goods", @goods_units}, {"services", @service_units}]

  @doc "The item types an item or catalogue can carry: `goods`, `service`."
  @spec allowed_item_types() :: [String.t()]
  def allowed_item_types, do: @item_types

  @doc """
  Human-facing label of an item type (`"goods"` → "Goods", `"service"` →
  "Service"), translated. `nil` collapses to `""`; an unknown string passes
  through.
  """
  @spec item_type_label(term()) :: String.t()
  def item_type_label("goods"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "Goods")
  def item_type_label("service"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "Service")
  def item_type_label(other) when is_binary(other), do: other
  def item_type_label(_), do: ""

  @spec allowed_default_units() :: [String.t()]
  def allowed_default_units, do: @default_units

  @doc """
  Human-facing abbreviation for a measurement unit (`"piece"` → `"pc"`,
  `"m2"` → `"m²"`, `"running_meter"` → `"rm"`, …). Unknown strings pass
  through unchanged; `nil` and non-binaries collapse to `""`.

  Single source of truth for unit labels, shared by the items table and the
  item picker — each caller layers its own empty/placeholder handling on top.
  """
  @spec unit_label(term()) :: String.t()
  def unit_label(nil), do: ""
  def unit_label("piece"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "pc")
  def unit_label("set"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "set")
  def unit_label("pair"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "pair")
  def unit_label("sheet"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "sheet")
  def unit_label("m2"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "m²")
  def unit_label("running_meter"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "rm")
  def unit_label("hour"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "h")
  def unit_label("day"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "day")
  def unit_label("week"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "wk")
  def unit_label("month"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "mo")
  def unit_label("year"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "yr")
  def unit_label("service"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "service")
  def unit_label("visit"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "visit")
  def unit_label("km"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "km")
  def unit_label("pack"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "pack")
  def unit_label("roll"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "roll")
  def unit_label("kg"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "kg")
  def unit_label("litre"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "l")
  def unit_label("m3"), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "m³")
  def unit_label(other) when is_binary(other), do: other
  def unit_label(_), do: ""

  schema "phoenix_kit_cat_items" do
    field(:name, :string)
    field(:description, :string)
    field(:sku, :string)
    field(:base_price, :decimal)
    # Per-item markup override. `nil` means "inherit from the parent
    # catalogue's markup_percentage" (the pre-V97 default behavior); any
    # Decimal (including 0) overrides the catalogue's value for this item.
    field(:markup_percentage, :decimal)
    # Per-item discount override. Same inherit-or-override semantics as
    # markup_percentage: `nil` = inherit the catalogue's discount, any
    # Decimal (including 0) overrides. Added in V102.
    field(:discount_percentage, :decimal)
    # Smart-catalogue defaults (V102): the fallback value + unit applied
    # when a CatalogueRule row has nil `value`/`unit`. Lets a user set
    # "5% across everything" once and only override specific catalogues.
    # Only meaningful when the parent catalogue is kind: "smart".
    field(:default_value, :decimal)
    field(:default_unit, :string)
    field(:unit, :string, default: "piece")
    # Size in millimetres and the nominal pack (V7) — see "Dimensions" in
    # the moduledoc. Stored as given; their order is the host's to define.
    field(:length_mm, :decimal)
    field(:width_mm, :decimal)
    field(:thickness_mm, :decimal)
    field(:pack_size, :decimal)
    # Generated by Postgres from the three above; never written from here.
    field(:area_m2, :decimal, writable: :never, read_after_writes: true)
    field(:volume_m3, :decimal, writable: :never, read_after_writes: true)
    # Goods or service (V4). `nil` means "as in the catalogue", the same
    # inherit-or-override scheme as markup/discount — resolve it with
    # `effective_type/1,2`, never read it raw.
    field(:item_type, :string)
    field(:status, :string, default: "active")
    field(:position, :integer, default: 0)
    field(:data, :map, default: %{})
    # Free text for an AI that reads the catalogue (V5) — see
    # `PhoenixKitCatalogue.Schemas.Catalogue`'s field of the same name.
    field(:ai_notes, :string)
    # Per-language public URL slug (lang -> value), projected for
    # uniqueness by the `trg_cat_item_slugs` trigger into
    # `phoenix_kit_cat_item_slugs`. See `PhoenixKitCatalogue.Catalogue.Slugs`.
    field(:slug, :map, default: %{})

    belongs_to(:catalogue, PhoenixKitCatalogue.Schemas.Catalogue,
      foreign_key: :catalogue_uuid,
      references: :uuid,
      type: UUIDv7
    )

    belongs_to(:category, PhoenixKitCatalogue.Schemas.Category,
      foreign_key: :category_uuid,
      references: :uuid,
      type: UUIDv7
    )

    # The manufacturer is a FEDERATED reference, not an association: `{source,
    # uuid}` addressing either a local `phoenix_kit_cat_manufacturers` row or a
    # CRM party (V179 dropped the FK that made only the former possible). There
    # is deliberately no `belongs_to` — preloading one would resolve local rows
    # and silently yield `nil` for every CRM-sourced manufacturer, which is the
    # blank-name class of bug this design exists to avoid.
    #
    # Resolve through `PhoenixKitCatalogue.Catalogue.Manufacturers.resolve/1`,
    # or `resolve_many/1` + `hydrate/1` for a page of items, which stamps
    # `:manufacturer_name` below.
    field(:manufacturer_uuid, UUIDv7)
    field(:manufacturer_source, :string, default: "local")

    # TOMBSTONE, not a cache: read only when the reference resolves to nothing
    # (party deleted, CRM uninstalled, dangling uuid). Never the display source.
    field(:manufacturer_name_snapshot, :string)

    # Stamped by `Manufacturers.hydrate/1`; nil means "not hydrated", which is
    # not the same as "no manufacturer".
    field(:manufacturer_name, :string, virtual: true)

    has_many(:catalogue_rules, PhoenixKitCatalogue.Schemas.CatalogueRule,
      foreign_key: :item_uuid,
      references: :uuid
    )

    # One assignment per item today (DB-unique on item_uuid); modeled as a
    # join row so multi-group later is an index swap, not a data migration.
    has_one(:attribute_group_assignment, PhoenixKitCatalogue.Schemas.ItemAttributeGroup,
      foreign_key: :item_uuid,
      references: :uuid
    )

    has_one(:attribute_group, through: [:attribute_group_assignment, :attribute_group])

    timestamps(type: :utc_datetime)
  end

  @required_fields [:name, :catalogue_uuid]
  @optional_fields [
    :description,
    :ai_notes,
    :sku,
    :base_price,
    :markup_percentage,
    :discount_percentage,
    :default_value,
    :default_unit,
    :unit,
    :length_mm,
    :width_mm,
    :thickness_mm,
    :pack_size,
    :item_type,
    :status,
    :position,
    :category_uuid,
    :manufacturer_uuid,
    :manufacturer_source,
    :manufacturer_name_snapshot,
    :data,
    :slug
  ]

  @spec changeset(t() | Ecto.Changeset.t(t()), map()) :: Ecto.Changeset.t(t())
  def changeset(item, attrs) do
    item
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> update_change(:data, &drop_nil_data_values/1)
    |> validate_required(@required_fields)
    |> validate_length(:name, min: 1, max: 255)
    |> validate_length(:sku, max: 100)
    |> validate_length(:ai_notes,
      max: CatalogueSchema.ai_notes_max_length()
    )
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:unit, @units)
    |> validate_inclusion(:manufacturer_source, @manufacturer_sources)
    |> validate_number(:base_price, greater_than_or_equal_to: 0)
    |> validate_column_digits(:base_price)
    |> validate_number(:markup_percentage, greater_than_or_equal_to: 0)
    |> validate_column_digits(:markup_percentage)
    |> validate_number(:discount_percentage,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 100
    )
    |> validate_number(:default_value, greater_than_or_equal_to: 0)
    |> validate_column_digits(:default_value)
    |> validate_positive(:length_mm)
    |> validate_positive(:width_mm)
    |> validate_positive(:thickness_mm)
    |> validate_positive(:pack_size)
    |> validate_inclusion(:default_unit, @default_units ++ [nil])
    |> validate_inclusion(:item_type, @item_types ++ [nil])
    |> foreign_key_constraint(:catalogue_uuid)
    |> foreign_key_constraint(:category_uuid)
    |> unique_constraint(:slug,
      name: "phoenix_kit_cat_item_slugs_pkey",
      message: "is already taken in this language"
    )
    |> unique_constraint(:data,
      name: "phoenix_kit_cat_items_external_id_uniq",
      message: "external_id is already taken in this catalogue"
    )
  end

  # Above zero and within the column, with the V7 CHECK of the same rule
  # named so a write that skips the validation still comes back as a
  # changeset error.
  defp validate_positive(changeset, field) do
    changeset
    |> validate_number(field, greater_than: 0)
    |> validate_column_digits(field)
    |> check_constraint(field,
      name: "phoenix_kit_cat_items_#{field}_check",
      message: "must be greater than 0"
    )
  end

  @doc """
  Adds an error when the decimal in `field` would not fit its column
  (`length_mm` / `width_mm` / `thickness_mm`: 7 integer digits and 3
  decimals; `pack_size`, and the supplier row's `unit_cost` and
  `min_order_qty`: 10 and 4) — Postgres would raise on the first and round
  the second away. `base_price`, `markup_percentage` and `default_value`
  keep Postgres's rounding of extra decimals and are refused only when the
  rounded value has too many integer digits. `ItemSupplierInfo` and
  `CatalogueRule` use it for their own columns of those types.
  """
  @spec validate_column_digits(Ecto.Changeset.t(), atom()) :: Ecto.Changeset.t()
  def validate_column_digits(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      case column_digits_error(field, value) do
        nil -> []
        message -> [{field, message}]
      end
    end)
  end

  @doc """
  Whether `value` fits the column of `field` (see
  `validate_column_digits/2`). The importer asks it so a value the column
  cannot hold is a row error, not a failed import.
  """
  @spec fits_column?(atom(), Decimal.t()) :: boolean()
  def fits_column?(field, %Decimal{} = value), do: column_digits_error(field, value) == nil

  defp column_digits_error(field, %Decimal{coef: coef} = value)
       when is_integer(coef) and is_map_key(@rounded_column_digits, field) do
    {integers, places} = Map.fetch!(@rounded_column_digits, field)
    limit = Decimal.new(1, 1, integers)

    magnitude = Decimal.abs(value)

    # The size is compared before the rounding too: `Decimal.round/2` raises
    # on a number with more digits than its precision ("1e400").
    if Decimal.compare(magnitude, limit) == :lt and
         Decimal.compare(Decimal.round(magnitude, places), limit) == :lt,
       do: nil,
       else: "must be less than #{Decimal.to_string(limit, :normal)}"
  end

  defp column_digits_error(field, %Decimal{coef: coef} = value) when is_integer(coef) do
    {integers, places} = Map.fetch!(@column_digits, field)
    limit = Decimal.new(1, 1, integers)

    cond do
      Decimal.compare(Decimal.abs(value), limit) != :lt ->
        "must be less than #{Decimal.to_string(limit, :normal)}"

      decimal_places(value) > places ->
        "has more than #{places} decimal places"

      true ->
        nil
    end
  end

  defp column_digits_error(_field, _value), do: "is invalid"

  defp decimal_places(%Decimal{} = value) do
    case Decimal.normalize(value) do
      %Decimal{exp: exp} when exp < 0 -> -exp
      _ -> 0
    end
  end

  @doc """
  Area of one unit in m² — `length_mm × width_mm` — as an exact decimal, or
  `nil` when either is not set. Computed from the struct, so it answers for
  an item that is not saved yet; the stored `area_m2` column holds the same
  value.
  """
  @spec area_m2(t()) :: Decimal.t() | nil
  def area_m2(%__MODULE__{length_mm: %Decimal{} = length, width_mm: %Decimal{} = width}) do
    length |> Decimal.mult(width) |> Decimal.mult(@mm2_to_m2)
  end

  def area_m2(%__MODULE__{}), do: nil

  @doc """
  Volume of one unit in m³ — `length_mm × width_mm × thickness_mm` — as an
  exact decimal, or `nil` when any of the three is not set. The stored
  `volume_m3` column holds the same value.
  """
  @spec volume_m3(t()) :: Decimal.t() | nil
  def volume_m3(%__MODULE__{
        length_mm: %Decimal{} = length,
        width_mm: %Decimal{} = width,
        thickness_mm: %Decimal{} = thickness
      }) do
    length |> Decimal.mult(width) |> Decimal.mult(thickness) |> Decimal.mult(@mm3_to_m3)
  end

  def volume_m3(%__MODULE__{}), do: nil

  # `nil` is never a legitimate STORED value for a top-level `data` key —
  # a caller that wants to clear one (see
  # `PhoenixKitCatalogue.Attachments.inject_attachment_data/2` /
  # `inject_media_order/2`, which write an explicit `nil` as their
  # "absent, not merely untouched" signal for
  # `Catalogue.update_item/3`'s `:data_owned_keys` splicing) means
  # "this key doesn't exist", not "this key's value is JSON null". Drop
  # such entries here so every write path lands on the same shape a
  # record that never had the key would have — `create_item/2`, a plain
  # `update_item/2` with no `:data_owned_keys`, and the owned-keys path
  # (which resolves its own `nil` markers before the changeset ever
  # runs, but a caller could still hand one straight to `changeset/2`).
  # Top-level only: nested per-language/extension subtrees keep
  # whatever shape their own owner gives them.
  defp drop_nil_data_values(data) when is_map(data),
    do: Map.reject(data, fn {_k, v} -> is_nil(v) end)

  defp drop_nil_data_values(other), do: other

  @doc """
  The item type that actually applies — the item's own `item_type` if set,
  otherwise `catalogue_type`, otherwise `"goods"`. Pure, like
  `effective_markup/2`: pass `nil` for an item without a catalogue.
  """
  @spec effective_type(t(), String.t() | nil) :: String.t()
  def effective_type(%__MODULE__{item_type: type}, catalogue_type),
    do: type || catalogue_type || "goods"

  @doc """
  The item type that actually applies, read from the item's preloaded
  catalogue — or, when `:catalogue` is not loaded, from its preloaded
  `category.catalogue`. An item with no catalogue reads as goods (unless it
  names its own type).

  For callers that GUARANTEE the preload (`Catalogue.list_items_by_uuids/2`
  loads `:catalogue`): with neither loaded it raises `ArgumentError`, even for an
  item that names its own type, so a missing preload fails on the first
  item rather than on the first inheriting one. UI code that cannot
  guarantee it uses `PhoenixKitCatalogue.Catalogue.effective_item_type/1`,
  which loads what is missing and never raises.
  """
  @spec effective_type(t()) :: String.t()
  def effective_type(%__MODULE__{} = item), do: effective_type(item, loaded_catalogue_type(item))

  @doc "Whether the item is a service — `effective_type/1` (same preload contract)."
  @spec service?(t()) :: boolean()
  def service?(%__MODULE__{} = item), do: effective_type(item) == "service"

  defp loaded_catalogue_type(%{catalogue: %{item_type: type}}), do: type
  defp loaded_catalogue_type(%{catalogue: nil}), do: nil
  defp loaded_catalogue_type(%{category: %{catalogue: %{item_type: type}}}), do: type
  defp loaded_catalogue_type(%{category: %{catalogue: nil}}), do: nil

  defp loaded_catalogue_type(%{uuid: uuid}) do
    raise ArgumentError,
          "Item.effective_type/1 needs the item's :catalogue (or category: :catalogue) " <>
            "preloaded, item #{inspect(uuid)} has neither — preload it, or use " <>
            "Catalogue.effective_item_type/1"
  end

  @doc """
  Calculates the sale price for an item.

  `catalogue_markup` is the fallback markup used when the item has no
  override of its own. The item's `markup_percentage` takes precedence
  if set (including an explicit `0`, which means "sell at base price
  even if the catalogue has a markup"). A `nil` catalogue_markup with a
  `nil` item override returns the base price unchanged.

  Returns `nil` if the item has no base price. Both percentage values
  should be `Decimal`s (e.g., `Decimal.new("15.0")` for 15%).

  ## Examples

      # Item has no override — inherits catalogue's 20%
      Item.sale_price(%Item{base_price: Decimal.new("100"), markup_percentage: nil}, Decimal.new("20"))
      #=> Decimal.new("120.00")

      # Item explicitly overrides to 50% — catalogue markup is ignored
      Item.sale_price(%Item{base_price: Decimal.new("100"), markup_percentage: Decimal.new("50")}, Decimal.new("20"))
      #=> Decimal.new("150.00")

      # Item override of 0 means "sell at base price" even if catalogue marks up
      Item.sale_price(%Item{base_price: Decimal.new("100"), markup_percentage: Decimal.new("0")}, Decimal.new("20"))
      #=> Decimal.new("100.00")
  """
  @spec sale_price(t(), Decimal.t() | nil) :: Decimal.t() | nil
  def sale_price(%__MODULE__{base_price: nil}, _catalogue_markup), do: nil

  def sale_price(%__MODULE__{base_price: base_price} = item, catalogue_markup) do
    case effective_markup(item, catalogue_markup) do
      nil ->
        base_price

      markup ->
        multiplier = Decimal.add(Decimal.new("1"), Decimal.div(markup, Decimal.new("100")))
        base_price |> Decimal.mult(multiplier) |> Decimal.round(2)
    end
  end

  @doc """
  Returns the markup percentage that actually applies to an item — the
  item's own `markup_percentage` if set, otherwise `catalogue_markup`.

  `nil` on both sides means "no markup at all" and the item should be
  sold at its base price. Callers that only need to *display* which
  markup is active (without computing a price) can use this directly.
  """
  @spec effective_markup(t(), Decimal.t() | nil) :: Decimal.t() | nil
  def effective_markup(%__MODULE__{markup_percentage: nil}, catalogue_markup),
    do: catalogue_markup

  def effective_markup(%__MODULE__{markup_percentage: override}, _catalogue_markup),
    do: override

  @doc """
  Returns the discount percentage that actually applies to an item — the
  item's own `discount_percentage` if set, otherwise `catalogue_discount`.

  Mirrors `effective_markup/2`: `nil` on the item means "inherit the
  catalogue's discount", any Decimal (including `0`) overrides. `nil` on
  both sides means "no discount at all".

  Use this when you need to display which discount is active without
  computing the final price.
  """
  @spec effective_discount(t(), Decimal.t() | nil) :: Decimal.t() | nil
  def effective_discount(%__MODULE__{discount_percentage: nil}, catalogue_discount),
    do: catalogue_discount

  def effective_discount(%__MODULE__{discount_percentage: override}, _catalogue_discount),
    do: override

  @doc """
  Returns the final price for an item — `base_price` with the effective
  markup applied, then the effective discount subtracted.

  The chain is `base → markup → discount`:

      sale_price  = base_price * (1 + effective_markup   / 100)
      final_price = sale_price  * (1 -  effective_discount / 100)

  `catalogue_markup` and `catalogue_discount` are the fallbacks used when
  the item has no matching override of its own. `nil` on either side
  means "no markup / no discount on that leg"; the other leg still applies.

  Returns `nil` when `base_price` is `nil`. Result is rounded to 2
  decimal places. Percentage values should be `Decimal`s (e.g.
  `Decimal.new("15.0")`).

  ## Examples

      # 100 * 1.20 * 0.90 = 108.00
      Item.final_price(
        %Item{base_price: Decimal.new("100"), markup_percentage: nil, discount_percentage: nil},
        Decimal.new("20"),
        Decimal.new("10")
      )
      #=> Decimal.new("108.00")

      # Per-item discount 0 overrides a catalogue discount of 10 →
      # final equals sale_price
      Item.final_price(
        %Item{base_price: Decimal.new("100"), discount_percentage: Decimal.new("0")},
        Decimal.new("20"),
        Decimal.new("10")
      )
      #=> Decimal.new("120.00")
  """
  @spec final_price(t(), Decimal.t() | nil, Decimal.t() | nil) :: Decimal.t() | nil
  def final_price(%__MODULE__{base_price: nil}, _catalogue_markup, _catalogue_discount), do: nil

  def final_price(%__MODULE__{} = item, catalogue_markup, catalogue_discount) do
    with %Decimal{} = sale <- sale_price(item, catalogue_markup) do
      case effective_discount(item, catalogue_discount) do
        nil -> sale
        discount -> apply_discount(sale, discount)
      end
    end
  end

  @doc """
  Returns the Decimal amount subtracted by the discount for an item —
  i.e. `sale_price - final_price`. Useful for "You save $X" UI.

  Returns `nil` when `base_price` is `nil` or when no discount applies
  (both catalogue and item discount are `nil`).
  """
  @spec discount_amount(t(), Decimal.t() | nil, Decimal.t() | nil) :: Decimal.t() | nil
  def discount_amount(%__MODULE__{base_price: nil}, _catalogue_markup, _catalogue_discount),
    do: nil

  def discount_amount(%__MODULE__{} = item, catalogue_markup, catalogue_discount) do
    case effective_discount(item, catalogue_discount) do
      nil ->
        nil

      _discount ->
        with %Decimal{} = sale <- sale_price(item, catalogue_markup),
             %Decimal{} = final <- final_price(item, catalogue_markup, catalogue_discount) do
          Decimal.sub(sale, final) |> Decimal.round(2)
        end
    end
  end

  defp apply_discount(sale_price, discount) do
    multiplier = Decimal.sub(Decimal.new("1"), Decimal.div(discount, Decimal.new("100")))
    sale_price |> Decimal.mult(multiplier) |> Decimal.round(2)
  end
end
