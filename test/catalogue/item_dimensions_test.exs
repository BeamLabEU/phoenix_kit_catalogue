defmodule PhoenixKitCatalogue.Catalogue.ItemDimensionsTest do
  @moduledoc """
  The V7 fields through the context: dimensions and pack size on an item,
  the area and volume Postgres derives, the cost unit and pack size on a
  supplier row, and `create_item/2` inside a caller's transaction.
  """
  use PhoenixKitCatalogue.DataCase, async: true

  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Catalogue.PubSub
  alias PhoenixKitCatalogue.Schemas.Item

  defp d(value), do: Decimal.new(value)

  defp same?(%Decimal{} = a, b), do: Decimal.equal?(a, d(b))

  setup do
    {:ok, catalogue} = Catalogue.create_catalogue(%{name: "Sheet goods"})
    %{catalogue: catalogue}
  end

  defp plywood(catalogue, attrs \\ %{}) do
    Catalogue.create_item(
      Map.merge(
        %{
          name: "Birch plywood 18 mm",
          catalogue_uuid: catalogue.uuid,
          unit: "sheet",
          length_mm: 2500,
          width_mm: 1250,
          thickness_mm: 18,
          pack_size: 40
        },
        attrs
      )
    )
  end

  describe "create_item/2 and update_item/3" do
    test "one call creates the whole specification, area and volume included", %{catalogue: c} do
      assert {:ok, item} = plywood(c)

      assert same?(item.length_mm, 2500)
      assert same?(item.width_mm, 1250)
      assert same?(item.thickness_mm, 18)
      assert same?(item.pack_size, 40)
      # What Postgres generated comes back on the struct…
      assert same?(item.area_m2, "3.125")
      assert same?(item.volume_m3, "0.05625")
      # …and is what the pure functions compute.
      assert Decimal.equal?(item.area_m2, Item.area_m2(item))
      assert Decimal.equal?(item.volume_m3, Item.volume_m3(item))

      reloaded = Catalogue.get_item(item.uuid)
      assert same?(reloaded.volume_m3, "0.05625")
    end

    test "the stored and the computed values agree across a range of sizes", %{catalogue: c} do
      for {l, w, t} <- [
            {"2500", "1250", "6.5"},
            {"1525", "1525", "9"},
            {"3050", "1525", "21"},
            {"2440.5", "1220.25", "0.7"},
            {"0.001", "0.001", "0.001"}
          ] do
        assert {:ok, item} = plywood(c, %{length_mm: l, width_mm: w, thickness_mm: t})
        assert Decimal.equal?(item.area_m2, Item.area_m2(item)), "#{l} × #{w}"
        assert Decimal.equal?(item.volume_m3, Item.volume_m3(item)), "#{l} × #{w} × #{t}"
      end
    end

    test "dimensions are stored as given: cross grain is not turned into long grain",
         %{catalogue: c} do
      assert {:ok, cross} = plywood(c, %{length_mm: 1250, width_mm: 2500})
      assert same?(cross.length_mm, 1250)
      assert same?(cross.width_mm, 2500)

      reloaded = Catalogue.get_item(cross.uuid)
      assert same?(reloaded.length_mm, 1250)
      assert same?(reloaded.width_mm, 2500)
    end

    test "6.5 mm keeps its precision", %{catalogue: c} do
      assert {:ok, item} = plywood(c, %{thickness_mm: "6.5"})
      assert same?(Catalogue.get_item(item.uuid).thickness_mm, "6.5")
      assert same?(item.volume_m3, "0.0203125")
    end

    test "every new field is optional", %{catalogue: c} do
      assert {:ok, item} = Catalogue.create_item(%{name: "Hinge", catalogue_uuid: c.uuid})
      assert item.length_mm == nil
      assert item.pack_size == nil
      assert item.area_m2 == nil
      assert item.volume_m3 == nil
    end

    test "an update recomputes the volume, and clearing a dimension clears it", %{catalogue: c} do
      {:ok, item} = plywood(c)

      assert {:ok, thicker} = Catalogue.update_item(item, %{thickness_mm: 21})
      assert same?(thicker.volume_m3, "0.065625")

      assert {:ok, flat} = Catalogue.update_item(thicker, %{thickness_mm: nil})
      assert flat.volume_m3 == nil
      assert same?(flat.area_m2, "3.125")
    end

    test "zero and negative values are refused", %{catalogue: c} do
      for field <- [:length_mm, :width_mm, :thickness_mm, :pack_size], value <- [0, -1] do
        assert {:error, changeset} = plywood(c, %{field => value})
        assert %{^field => ["must be greater than 0"]} = errors_on(changeset)
      end
    end

    test "a value the column cannot hold is a changeset error, never a raise or a rounding",
         %{catalogue: c} do
      for field <- [:length_mm, :width_mm, :thickness_mm] do
        assert {:error, cs} = plywood(c, %{field => "10000000"})
        assert %{^field => ["must be less than 10000000"]} = errors_on(cs)

        assert {:error, cs} = plywood(c, %{field => "18.0004"})
        assert %{^field => ["has more than 3 decimal places"]} = errors_on(cs)

        # Positive, but Postgres would round it to 0.
        assert {:error, cs} = plywood(c, %{field => "0.0004"})
        assert %{^field => ["has more than 3 decimal places"]} = errors_on(cs)
      end

      assert {:error, cs} = plywood(c, %{pack_size: "10000000000"})
      assert %{pack_size: ["must be less than 10000000000"]} = errors_on(cs)

      assert {:error, cs} = plywood(c, %{pack_size: "1.00001"})
      assert %{pack_size: ["has more than 4 decimal places"]} = errors_on(cs)

      # The largest values the columns keep are written as given.
      assert {:ok, item} = plywood(c, %{length_mm: "9999999.999", pack_size: "9999999999.9999"})
      assert same?(Catalogue.get_item(item.uuid).length_mm, "9999999.999")
    end

    test "the area and volume cannot be set from attrs", %{catalogue: c} do
      assert {:ok, item} = plywood(c, %{area_m2: 99, volume_m3: 99})
      assert same?(item.area_m2, "3.125")
      assert same?(item.volume_m3, "0.05625")
    end

    test "a saved item converts", %{catalogue: c} do
      {:ok, item} = plywood(c)
      assert {:ok, m3} = Catalogue.convert(item, 1000, "sheet", "m3")
      assert same?(m3, "56.25")
      assert {:ok, sheets} = Catalogue.convert(item, "56.25", "m3", "sheet")
      assert same?(sheets, 1000)
    end

    test "a host can sum volumes in SQL", %{catalogue: c} do
      {:ok, a} = plywood(c)
      {:ok, b} = plywood(c, %{thickness_mm: "6.5"})

      total =
        Repo.one(
          from(i in Item,
            where: i.uuid in ^[a.uuid, b.uuid],
            select: sum(i.volume_m3 * 1000)
          )
        )

      # 1000 × (0.05625 + 0.0203125)
      assert same?(total, "76.5625")

      by_thickness =
        Repo.all(
          from(i in Item,
            where: i.uuid in ^[a.uuid, b.uuid],
            order_by: i.thickness_mm,
            select: i.uuid
          )
        )

      assert by_thickness == [b.uuid, a.uuid]
    end

    test "a duplicate keeps the dimensions and the pack size", %{catalogue: c} do
      {:ok, item} = plywood(c)
      assert {:ok, copy} = Catalogue.duplicate_item(item)
      copy = Catalogue.get_item(copy.uuid)

      assert same?(copy.length_mm, 2500)
      assert same?(copy.thickness_mm, 18)
      assert same?(copy.pack_size, 40)
      assert same?(copy.volume_m3, "0.05625")
    end
  end

  describe "filtering and sorting by size" do
    setup %{catalogue: c} do
      {:ok, t65} = plywood(c, %{name: "P 6.5", thickness_mm: "6.5"})
      {:ok, t12} = plywood(c, %{name: "P 12", thickness_mm: 12, length_mm: 1525, width_mm: 1525})
      {:ok, t18} = plywood(c, %{name: "P 18", thickness_mm: 18})
      {:ok, bare} = Catalogue.create_item(%{name: "P bare", catalogue_uuid: c.uuid})
      %{t65: t65, t12: t12, t18: t18, bare: bare}
    end

    defp names(items), do: items |> Enum.map(& &1.name) |> Enum.sort()

    defp listed(c, opts),
      do: Catalogue.list_uncategorized_items_paged(c.uuid, [limit: 50] ++ opts)

    test "an exact value, a range and an open end", %{catalogue: c} do
      assert names(listed(c, dimensions: %{thickness_mm: 18})) == ["P 18"]
      assert names(listed(c, dimensions: %{thickness_mm: "6.5"})) == ["P 6.5"]
      assert names(listed(c, dimensions: %{thickness_mm: {12, 18}})) == ["P 12", "P 18"]
      assert names(listed(c, dimensions: %{thickness_mm: {nil, 12}})) == ["P 12", "P 6.5"]
      assert names(listed(c, dimensions: %{thickness_mm: {7, nil}})) == ["P 12", "P 18"]
      # Rules on several dimensions all hold.
      assert names(listed(c, dimensions: %{thickness_mm: {6, 18}, length_mm: 2500})) ==
               ["P 18", "P 6.5"]

      assert names(listed(c, dimensions: [{"width_mm", 1525}])) == ["P 12"]
    end

    test "no rule is no filter, and an item without the dimension never matches one",
         %{catalogue: c} do
      everything = ["P 12", "P 18", "P 6.5", "P bare"]
      assert names(listed(c, [])) == everything
      assert names(listed(c, dimensions: nil)) == everything
      assert names(listed(c, dimensions: %{})) == everything
      assert names(listed(c, dimensions: %{thickness_mm: {nil, nil}})) == everything
      refute "P bare" in names(listed(c, dimensions: %{thickness_mm: {0, nil}}))
    end

    test "the counts, the search and the API paging take the same rule", %{catalogue: c} do
      rule = [dimensions: %{thickness_mm: {12, 18}}]

      assert Catalogue.uncategorized_count_for_catalogue(c.uuid, rule) == 2

      assert names(Catalogue.search_items("P", [catalogue_uuids: [c.uuid]] ++ rule)) ==
               ["P 12", "P 18"]

      assert Catalogue.count_search_items("P", [catalogue_uuids: [c.uuid]] ++ rule) == 2

      assert %{items: items} = Catalogue.list_items_keyset([catalogue_uuid: c.uuid] ++ rule)
      assert names(items) == ["P 12", "P 18"]
      assert Catalogue.count_items_matching([catalogue_uuid: c.uuid] ++ rule) == 2
    end

    test "a key that is no dimension, or a value that is no number, is refused", %{catalogue: c} do
      assert_raise ArgumentError, fn -> listed(c, dimensions: %{depth: 1}) end
      assert_raise ArgumentError, fn -> listed(c, dimensions: %{thickness_mm: "thick"}) end
      assert_raise ArgumentError, fn -> listed(c, dimensions: %{thickness_mm: 1.5}) end
    end

    test "sorting by a size column puts items without it last, both ways", %{catalogue: c} do
      order = fn opts -> c |> listed(opts) |> Enum.map(& &1.name) end

      assert order.(sort_by: :thickness_mm, sort_dir: :asc) == ["P 6.5", "P 12", "P 18", "P bare"]

      assert order.(sort_by: :thickness_mm, sort_dir: :desc) == [
               "P 18",
               "P 12",
               "P 6.5",
               "P bare"
             ]

      assert order.(sort_by: :volume_m3, sort_dir: :asc) == ["P 6.5", "P 12", "P 18", "P bare"]
      assert order.(sort_by: :length_mm, sort_dir: :asc) |> hd() == "P 12"

      searched =
        "P"
        |> Catalogue.search_items(catalogue_uuids: [c.uuid], order: {:thickness_mm, :desc})
        |> Enum.map(& &1.name)

      assert searched == ["P 18", "P 12", "P 6.5", "P bare"]
    end

    test "item_sort_fields/0 names the size columns" do
      fields = Catalogue.item_sort_fields()
      for field <- ~w(name sku thickness_mm volume_m3 pack_size)a, do: assert(field in fields)
      refute :position in fields
    end
  end

  describe "supplier info" do
    defp supplier_info(item, attrs) do
      Catalogue.create_supplier_info(
        Map.merge(
          %{item_uuid: item.uuid, supplier_uuid: UUIDv7.generate(), supplier_source: "local"},
          attrs
        )
      )
    end

    test "a cost per m³ with the supplier's own pack", %{catalogue: c} do
      {:ok, item} = plywood(c)

      assert {:ok, info} =
               supplier_info(item, %{
                 unit_cost: 830,
                 currency: "EUR",
                 cost_unit: "m3",
                 pack_size: 35
               })

      info = Catalogue.get_supplier_info(info.uuid)
      assert info.cost_unit == "m3"
      assert same?(info.pack_size, 35)

      assert {:ok, per_sheet} = Catalogue.supplier_cost_per(item, info, "sheet")
      assert same?(per_sheet, "46.6875")

      assert {:ok, per_pack} = Catalogue.supplier_cost_per(item, info, "pack")
      assert same?(per_pack, "1634.0625")

      assert {:ok, pack_m3} = Catalogue.convert(item, 1, "pack", "m3", supplier_info: info)
      assert same?(pack_m3, "1.96875")
    end

    test "both are optional; an unknown cost unit and a zero pack are refused", %{catalogue: c} do
      {:ok, item} = plywood(c)

      assert {:ok, info} = supplier_info(item, %{unit_cost: 46})
      assert info.cost_unit == nil
      assert info.pack_size == nil

      assert {:error, changeset} = supplier_info(item, %{cost_unit: "pallet"})
      assert %{cost_unit: ["is invalid"]} = errors_on(changeset)

      assert {:error, changeset} = supplier_info(item, %{pack_size: 0})
      assert %{pack_size: ["must be greater than 0"]} = errors_on(changeset)

      assert {:error, changeset} = supplier_info(item, %{pack_size: "99999999999"})
      assert %{pack_size: ["must be less than 10000000000"]} = errors_on(changeset)

      assert {:error, changeset} = supplier_info(item, %{unit_cost: "123456789012"})
      assert %{unit_cost: ["must be less than 10000000000"]} = errors_on(changeset)

      assert {:error, changeset} =
               supplier_info(item, %{supplier_sku: String.duplicate("x", 101)})

      assert %{supplier_sku: [_]} = errors_on(changeset)
    end

    test "a price revision keeps the cost unit and the pack size", %{catalogue: c} do
      {:ok, item} = plywood(c)

      {:ok, info} =
        supplier_info(item, %{unit_cost: 830, currency: "EUR", cost_unit: "m3", pack_size: 35})

      assert {:ok, successor} = Catalogue.revise_supplier_info_cost(info, Decimal.new(850))

      assert successor.uuid != info.uuid
      assert successor.cost_unit == "m3"
      assert same?(successor.pack_size, 35)
      assert same?(successor.unit_cost, 850)
    end
  end

  describe "create_item/2 inside the caller's transaction" do
    test "a rollback leaves no item and no activity entry", %{catalogue: c} do
      test_pid = self()

      assert {:error, :spec_taken} =
               Repo.transaction(fn ->
                 {:ok, item} = plywood(c, %{name: "Rolled back"})
                 send(test_pid, {:created, item.uuid})
                 # The host's own insert hits its unique index.
                 Repo.rollback(:spec_taken)
               end)

      assert_received {:created, uuid}
      assert Catalogue.get_item(uuid) == nil

      assert Repo.aggregate(
               from(a in "phoenix_kit_activities", where: a.resource_uuid == type(^uuid, UUIDv7)),
               :count
             ) == 0
    end

    test "with broadcast: false nothing is announced until the host does it after its commit",
         %{catalogue: c} do
      PubSub.subscribe()
      attrs = %{name: "Committed", catalogue_uuid: c.uuid, unit: "sheet", thickness_mm: 18}

      # Rolled back: no event at all.
      assert {:error, :spec_taken} =
               Repo.transaction(fn ->
                 {:ok, _item} = Catalogue.create_item(attrs, broadcast: false)
                 Repo.rollback(:spec_taken)
               end)

      refute_receive {:catalogue_data_changed, :item, _, _}, 50

      # Committed: the host announces it itself, once.
      assert {:ok, item} =
               Repo.transaction(fn ->
                 {:ok, item} = Catalogue.create_item(attrs, broadcast: false)
                 item
               end)

      refute_receive {:catalogue_data_changed, :item, _, _}, 50

      assert :ok =
               Catalogue.broadcast_item_batch_change(item.catalogue_uuid, :created, [item.uuid])

      catalogue_uuid = c.uuid
      item_uuid = item.uuid
      assert_receive {:catalogue_bulk_change, ^catalogue_uuid, :created, [^item_uuid], _from}
      assert_receive {:catalogue_data_changed, :item, nil, ^catalogue_uuid}
      assert Catalogue.get_item(item.uuid)
      # The committed item has its activity entry; the rolled-back one has none.
      assert_activity_logged("item.created", resource_uuid: item.uuid)
    end

    test "without it the event goes out before the caller commits — the documented default",
         %{catalogue: c} do
      PubSub.subscribe()
      catalogue_uuid = c.uuid

      assert {:error, :spec_taken} =
               Repo.transaction(fn ->
                 {:ok, item} =
                   Catalogue.create_item(%{name: "Early", catalogue_uuid: c.uuid})

                 assert_receive {:catalogue_data_changed, :item, uuid, ^catalogue_uuid}
                 assert uuid == item.uuid
                 Repo.rollback(:spec_taken)
               end)
    end

    test "an invalid item rolls the caller's transaction back", %{catalogue: c} do
      assert {:error, :rollback} =
               Repo.transaction(fn ->
                 assert {:error, %Ecto.Changeset{}} =
                          Catalogue.create_item(%{
                            name: "Bad",
                            catalogue_uuid: c.uuid,
                            thickness_mm: -1
                          })

                 :unreachable_commit
               end)
    end
  end
end
