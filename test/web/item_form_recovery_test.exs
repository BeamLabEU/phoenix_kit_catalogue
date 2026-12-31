defmodule PhoenixKitCatalogue.Web.ItemFormRecoveryTest do
  @moduledoc """
  A reconnect mounts a new item form from the database, and LiveView sends
  it the fields the old page still shows. These tests do the same: read the
  old page's `#item-form` as a browser would, and push it to a second view
  under the event the new form names. Whatever a test expects to survive is
  then saved and read back from the database.
  """

  use PhoenixKitCatalogue.LiveCase

  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Catalogue.AttributeSets
  alias PhoenixKitCatalogue.Catalogue.ItemSupplierInfos
  alias PhoenixKitWeb.Components.TreePicker
  alias Plug.Conn.Query

  @base "/en/admin/catalogues"

  @elsewhere "This item was changed elsewhere while the connection was down."
  @rules_gone "Rules for catalogues that are no longer available were not restored."
  @suppliers_gone "Changes for suppliers that are no longer available were not restored."
  @sets_gone "Attribute sets or values that are no longer available were not restored."
  @dependencies_gone "Dependencies that are no longer available were not restored."

  defp edit_url(item), do: "#{@base}/items/#{item.uuid}/edit"
  defp new_url(catalogue), do: "#{@base}/#{catalogue.uuid}/items/new"

  defp open(conn, url) do
    {:ok, view, _html} = live(conn, url)
    view
  end

  # ── The browser's side of a reconnect ────────────────────────────────

  # What the old page shows when the connection drops. Read it before the
  # foreign change in a test: a connected page would be refreshed by it.
  defp page(view), do: view |> render() |> form_params()

  # The Dependencies rows are a form of their own, recovered first, as the
  # browser does: in the order the forms stand on the page.
  defp rows_page(view), do: view |> render() |> form_params("#dependency-rows-form")

  defp reconnect_rows(conn, url, rows, offline \\ & &1) do
    view = open(conn, url)
    event = recovery_event(render(view), "#dependency-rows-form")
    render_hook(view, event, offline.(rows))
    view
  end

  # The new process takes those fields. `offline` changes them the way
  # typing or ticking with no connection would.
  defp reconnect(conn, url, page, offline \\ & &1) do
    view = open(conn, url)
    render_hook(view, recovery_event(render(view)), offline.(page))
    view
  end

  # What LiveView sends a form's recovery to: its `phx-auto-recover`, else
  # its `phx-change`.
  defp recovery_event(html, selector \\ "#item-form") do
    form = html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)

    List.first(LazyHTML.attribute(form, "phx-auto-recover")) ||
      List.first(LazyHTML.attribute(form, "phx-change"))
  end

  # The form's successful controls, as `FormData` collects them.
  defp form_params(html, selector \\ "#item-form") do
    form = html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)

    ~w(input select textarea)
    |> Enum.flat_map(fn tag ->
      for node <- LazyHTML.query(form, tag),
          attrs = attrs(node),
          name = attrs["name"],
          not Map.has_key?(attrs, "disabled"),
          value <- values(tag, node, attrs),
          do: {name, value}
    end)
    |> URI.encode_query()
    |> Query.decode()
  end

  # What one control sends: nothing, or its value.
  defp values("input", _node, attrs) do
    case attrs["type"] || "text" do
      type when type in ~w(file submit button reset image) -> []
      type when type in ~w(checkbox radio) -> checked(attrs)
      _ -> [attrs["value"] || ""]
    end
  end

  defp values("select", node, _attrs) do
    options = node |> LazyHTML.query("option") |> Enum.map(&attrs/1)
    chosen = Enum.find(options, &Map.has_key?(&1, "selected")) || List.first(options) || %{}
    [chosen["value"] || ""]
  end

  defp values("textarea", node, _attrs),
    do: [node |> LazyHTML.text() |> String.replace_prefix("\n", "")]

  defp checked(%{"checked" => _} = attrs), do: [attrs["value"] || "on"]
  defp checked(_attrs), do: []

  defp attrs(node), do: node |> LazyHTML.attributes() |> List.first() |> Map.new()

  defp save(view), do: view |> form("#item-form") |> render_submit()

  # A field typed into while the connection was down.
  defp put_field(params, path, value),
    do: put_in(params, Enum.map(path, &Access.key(&1, %{})), value)

  # ── Smart rules ──────────────────────────────────────────────────────

  defp smart(_context) do
    services = fixture_catalogue(%{name: "Services", kind: "smart"})
    kitchen = fixture_catalogue(%{name: "Kitchen"})
    hardware = fixture_catalogue(%{name: "Hardware"})

    item =
      fixture_item(%{
        name: "Delivery",
        catalogue_uuid: services.uuid,
        default_value: Decimal.new("5"),
        default_unit: "percent"
      })

    %{services: services, kitchen: kitchen, hardware: hardware, item: item}
  end

  defp tick(view, catalogue),
    do: render_click(view, "toggle_catalogue_rule", %{"uuid" => catalogue.uuid})

  defp type_value(view, catalogue, value) do
    render_hook(view, "set_catalogue_rule_value", %{"uuid" => catalogue.uuid, "value" => value})
  end

  defp pick_unit(view, catalogue, unit) do
    render_hook(view, "set_catalogue_rule_unit", %{
      "uuid" => catalogue.uuid,
      "rule_unit" => %{catalogue.uuid => unit}
    })
  end

  defp put_rules!(item, rules) do
    specs =
      for {{catalogue, value, unit}, position} <- Enum.with_index(rules) do
        %{
          referenced_catalogue_uuid: catalogue.uuid,
          value: value && Decimal.new(value),
          unit: unit,
          position: position
        }
      end

    {:ok, _} = Catalogue.put_catalogue_rules(item, specs)
  end

  defp saved_rules(item) do
    for rule <- Catalogue.list_catalogue_rules(item) do
      value = rule.value && rule.value |> Decimal.normalize() |> Decimal.to_string(:normal)
      {rule.referenced_catalogue_uuid, value, rule.unit}
    end
  end

  describe "smart rules" do
    setup :smart

    test "a ticked rule with its value and unit is still there", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      tick(view, c.kitchen)
      type_value(view, c.kitchen, "7,5")
      pick_unit(view, c.kitchen, "flat")

      view = reconnect(conn, edit_url(c.item), page(view))

      assert saved_rules(c.item) == [], "a reconnect writes nothing"
      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "7.5", "flat"}]
    end

    test "the order the rows were dragged into is kept", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}, {c.hardware, "2", "percent"}])
      view = open(conn, edit_url(c.item))

      render_hook(view, "reorder_catalogue_rules", %{
        "ordered_ids" => [c.hardware.uuid, c.kitchen.uuid]
      })

      view = reconnect(conn, edit_url(c.item), page(view))
      save(view)

      assert [{first, "2", _}, {second, "1", _}] = saved_rules(c.item)
      assert {first, second} == {c.hardware.uuid, c.kitchen.uuid}
    end

    test "a rule cleared before the connection dropped stays cleared", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))
      render_click(view, "clear_catalogue_rules", %{})

      view = reconnect(conn, edit_url(c.item), page(view))
      save(view)

      assert saved_rules(c.item) == []
    end

    test "a new item is created with the rules picked for it", %{conn: conn} = c do
      view = open(conn, new_url(c.services))

      view
      |> element("#item-form")
      |> render_change(%{"item" => %{"name" => "Assembly", "status" => "active"}})

      tick(view, c.kitchen)
      type_value(view, c.kitchen, "3")

      view = reconnect(conn, new_url(c.services), page(view))
      save(view)

      item =
        Enum.find(Catalogue.list_items_for_catalogue(c.services.uuid), &(&1.name == "Assembly"))

      assert saved_rules(item) == [{c.kitchen.uuid, "3", "percent"}]
    end

    test "a value typed while the connection was down, cursor still in the field",
         %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "5", "percent"}])
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          put_field(params, ["rule_value", c.kitchen.uuid], "9")
        end)

      # The server holds what the field shows: same id, so the cursor stays.
      assert has_element?(view, "#rule-value-#{c.kitchen.uuid}[value='9']")

      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "9", "percent"}]
    end

    test "a box ticked while the connection was down", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          put_field(params, ["rule_on", c.kitchen.uuid], "true")
        end)

      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, nil, "percent"}]
    end

    test "a zero emptied by the field taking focus is still zero", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "0", "flat"}])
      view = open(conn, edit_url(c.item))
      tick(view, c.hardware)

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          put_field(params, ["rule_value", c.kitchen.uuid], "")
        end)

      save(view)
      assert {c.kitchen.uuid, "0", "flat"} in saved_rules(c.item)
    end

    test "rules nobody touched here are read fresh", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))
      dropped = page(view)
      put_rules!(c.item, [{c.kitchen, "4", "percent"}, {c.hardware, "2", "flat"}])

      view = reconnect(conn, edit_url(c.item), dropped)

      refute render(view) =~ @elsewhere
      save(view)

      assert saved_rules(c.item) ==
               [{c.kitchen.uuid, "4", "percent"}, {c.hardware.uuid, "2", "flat"}]
    end

    test "a field whose value changed elsewhere is drawn anew, and its old blur writes nothing",
         %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))
      dropped = page(view)
      put_rules!(c.item, [{c.kitchen, "4", "percent"}])

      view = reconnect(conn, edit_url(c.item), dropped)
      refute has_element?(view, "#rule-value-#{c.kitchen.uuid}")

      # What Chromium sends when it removes the focused field: the old value.
      type_value(view, c.kitchen, "1")
      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "4", "percent"}]
    end

    test "the field drawn anew takes what is typed into it", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))
      dropped = page(view)
      put_rules!(c.item, [{c.kitchen, "4", "percent"}])
      view = reconnect(conn, edit_url(c.item), dropped)

      view
      |> element("input[phx-blur=set_catalogue_rule_value][phx-value-uuid='#{c.kitchen.uuid}']")
      |> render_blur(%{"value" => "6"})

      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "6", "percent"}]
    end

    test "a blur with no mark, or another's, writes nothing to a redrawn field",
         %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))
      dropped = page(view)
      put_rules!(c.item, [{c.kitchen, "4", "percent"}])
      view = reconnect(conn, edit_url(c.item), dropped)

      for mark <- [%{}, %{"mark" => "1"}, %{"mark" => ""}, %{"mark" => %{"a" => "b"}}] do
        render_hook(
          view,
          "set_catalogue_rule_value",
          Map.merge(%{"uuid" => c.kitchen.uuid, "value" => "1"}, mark)
        )
      end

      assert has_element?(view, "#item-form")
      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "4", "percent"}]
    end

    test "leaving a value field writes it on a page that never reconnected", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))

      view
      |> element("#rule-value-#{c.kitchen.uuid}")
      |> render_blur(%{"value" => "8"})

      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "8", "percent"}]
    end

    test "a saved rule of a catalogue trashed meanwhile stays, as without a reconnect",
         %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))
      tick(view, c.hardware)
      dropped = page(view)
      {:ok, _} = Catalogue.trash_catalogue(c.kitchen)

      view = reconnect(conn, edit_url(c.item), dropped)

      refute render(view) =~ @rules_gone
      save(view)

      assert Enum.sort(saved_rules(c.item)) ==
               Enum.sort([{c.kitchen.uuid, "1", "percent"}, {c.hardware.uuid, nil, "percent"}])
    end

    test "the client's _unused_ keys change nothing", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          params
          |> put_field(["rule_value", "_unused_" <> c.kitchen.uuid], "")
          |> put_field(["rule_on", "_unused_" <> c.hardware.uuid], "")
        end)

      refute render(view) =~ @elsewhere
      assert has_element?(view, "#rule-value-#{c.kitchen.uuid}")
      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "1", "percent"}]
    end

    test "changed here and elsewhere: the page wins, and says so", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      tick(view, c.kitchen)
      dropped = page(view)
      put_rules!(c.item, [{c.hardware, "2", "flat"}])

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @elsewhere
      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, nil, "percent"}]
    end

    test "a second reconnect still knows what the person started from", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      tick(view, c.kitchen)

      view = reconnect(conn, edit_url(c.item), page(view))
      refute render(view) =~ @elsewhere

      dropped = page(view)
      put_rules!(c.item, [{c.hardware, "2", "flat"}])
      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @elsewhere
      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, nil, "percent"}]
    end

    test "untouched rules stay fresh over two reconnects", %{conn: conn} = c do
      put_rules!(c.item, [{c.kitchen, "1", "percent"}])
      dropped = page(open(conn, edit_url(c.item)))
      put_rules!(c.item, [{c.kitchen, "2", "percent"}])
      view = reconnect(conn, edit_url(c.item), dropped)
      dropped = page(view)
      put_rules!(c.item, [{c.kitchen, "3", "percent"}])
      view = reconnect(conn, edit_url(c.item), dropped)

      save(view)
      assert saved_rules(c.item) == [{c.kitchen.uuid, "3", "percent"}]
    end

    test "a rule for a catalogue trashed meanwhile is left out, and says so",
         %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      tick(view, c.kitchen)
      tick(view, c.hardware)
      dropped = page(view)
      {:ok, _} = Catalogue.trash_catalogue(c.kitchen)

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @rules_gone
      save(view)
      assert saved_rules(c.item) == [{c.hardware.uuid, nil, "percent"}]
    end

    test "a forged rule for a smart catalogue is not taken", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          params
          |> Map.update!("rule_order", &[c.services.uuid | &1])
          |> put_field(["rule_on", c.services.uuid], "true")
        end)

      save(view)
      assert saved_rules(c.item) == []
    end
  end

  # ── Suppliers ────────────────────────────────────────────────────────

  defp standard(_context) do
    catalogue = fixture_catalogue(%{name: "Panels"})
    category = fixture_category(catalogue, %{name: "Oak"})
    item = fixture_item(%{name: "Oak Panel", category_uuid: category.uuid})
    acme = fixture_supplier(%{name: "Acme"})
    birch = fixture_supplier(%{name: "Birch"})

    %{catalogue: catalogue, category: category, item: item, acme: acme, birch: birch}
  end

  defp supplier_info!(item, supplier, cost) do
    {:ok, info} =
      Catalogue.create_supplier_info(%{
        "item_uuid" => item.uuid,
        "supplier_uuid" => supplier.uuid,
        "supplier_source" => "local",
        "supplier_name_snapshot" => supplier.name,
        "unit_cost" => cost
      })

    info
  end

  defp saved_costs(item) do
    for info <- ItemSupplierInfos.list_for_item(item.uuid), into: %{} do
      cost = info.unit_cost && info.unit_cost |> Decimal.normalize() |> Decimal.to_string(:normal)
      {info.supplier_uuid, {cost, info.is_primary}}
    end
  end

  defp add_supplier(view, supplier),
    do: render_hook(view, "stage_supplier_add", %{"supplier_add" => supplier.uuid})

  defp type_cost(view, supplier, cost) do
    view
    |> element("#item-form")
    |> render_change(%{"supplier_rows" => %{supplier.uuid => %{"unit_cost" => cost}}})
  end

  describe "suppliers" do
    setup :standard

    test "an added supplier, its cost and the primary chosen", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_supplier(view, c.acme)
      add_supplier(view, c.birch)
      type_cost(view, c.acme, "12,50")
      render_click(view, "stage_supplier_primary", %{"supplier" => c.birch.uuid})

      view = reconnect(conn, edit_url(c.item), page(view))

      assert saved_costs(c.item) == %{}, "a reconnect writes nothing"
      save(view)

      assert saved_costs(c.item) ==
               %{c.acme.uuid => {"12.5", false}, c.birch.uuid => {nil, true}}
    end

    test "a removed supplier stays removed", %{conn: conn} = c do
      supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      render_click(view, "stage_supplier_remove", %{"supplier" => c.acme.uuid})

      view = reconnect(conn, edit_url(c.item), page(view))
      save(view)

      assert saved_costs(c.item) == %{}
    end

    test "what the row dialog staged", %{conn: conn} = c do
      supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      render_click(view, "edit_supplier_info", %{"supplier" => c.acme.uuid})

      # A field of the dialog only: the row has no input for it.
      view
      |> form("#supplier-form", %{"supplier_info" => %{"pack_size" => "7"}})
      |> render_submit()

      view = reconnect(conn, edit_url(c.item), page(view))
      save(view)

      assert [%{pack_size: size}] = ItemSupplierInfos.list_for_item(c.item.uuid)
      assert Decimal.equal?(size, 7)
    end

    test "an untouched row's _unused_ keys change nothing", %{conn: conn} = c do
      supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          put_field(params, ["supplier_rows", c.acme.uuid, "_unused_unit_cost"], "")
        end)

      refute render(view) =~ @elsewhere
      assert has_element?(view, "#supplier-cost-#{c.acme.uuid}")
      save(view)
      assert saved_costs(c.item) == %{c.acme.uuid => {"10", true}}
    end

    test "a price nobody touched here is read fresh", %{conn: conn} = c do
      info = supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      dropped = page(view)
      {:ok, _} = Catalogue.update_supplier_info(info, %{"unit_cost" => "12"})

      view = reconnect(conn, edit_url(c.item), dropped)

      refute render(view) =~ @elsewhere
      save(view)
      assert saved_costs(c.item) == %{c.acme.uuid => {"12", true}}
    end

    test "adding one supplier leaves another's fresh price alone", %{conn: conn} = c do
      info = supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      add_supplier(view, c.birch)
      dropped = page(view)
      {:ok, _} = Catalogue.update_supplier_info(info, %{"unit_cost" => "12"})

      view = reconnect(conn, edit_url(c.item), dropped)
      assert render(view) =~ @elsewhere
      view = reconnect(conn, edit_url(c.item), page(view))

      save(view)

      assert saved_costs(c.item) ==
               %{c.acme.uuid => {"12", true}, c.birch.uuid => {nil, false}}
    end

    test "a price changed here and elsewhere stays this page's over two reconnects",
         %{conn: conn} = c do
      info = supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      type_cost(view, c.acme, "11")
      dropped = page(view)
      {:ok, _} = Catalogue.update_supplier_info(info, %{"unit_cost" => "12"})

      view = reconnect(conn, edit_url(c.item), dropped)
      assert render(view) =~ @elsewhere
      view = reconnect(conn, edit_url(c.item), page(view))
      assert render(view) =~ @elsewhere

      save(view)
      assert saved_costs(c.item) == %{c.acme.uuid => {"11", true}}
    end

    test "a row changed here and deleted elsewhere is left out, and says so",
         %{conn: conn} = c do
      info = supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      type_cost(view, c.acme, "11")
      dropped = page(view)
      {:ok, _} = Catalogue.delete_supplier_info(info)

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @suppliers_gone
      save(view)
      assert saved_costs(c.item) == %{}
    end

    test "a row removed here stays removed though it changed elsewhere", %{conn: conn} = c do
      info = supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))
      render_click(view, "stage_supplier_remove", %{"supplier" => c.acme.uuid})
      dropped = page(view)
      {:ok, _} = Catalogue.update_supplier_info(info, %{"unit_cost" => "12"})

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @elsewhere
      save(view)
      assert saved_costs(c.item) == %{}
    end

    test "a primary chosen here and another elsewhere leaves one", %{conn: conn} = c do
      cedar = fixture_supplier(%{name: "Cedar"})
      supplier_info!(c.item, c.acme, "10")
      supplier_info!(c.item, c.birch, "20")
      other = supplier_info!(c.item, cedar, "30")
      view = open(conn, edit_url(c.item))
      render_click(view, "stage_supplier_primary", %{"supplier" => c.birch.uuid})
      dropped = page(view)
      {:ok, _} = Catalogue.set_primary_supplier_info(other)

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @elsewhere
      save(view)

      assert for(
               %{is_primary: true} = info <- ItemSupplierInfos.list_for_item(c.item.uuid),
               do: info.supplier_uuid
             ) == [c.birch.uuid]
    end

    test "a price that is no number stays on screen as an error", %{conn: conn} = c do
      supplier_info!(c.item, c.acme, "10")
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          put_field(params, ["supplier_rows", c.acme.uuid, "unit_cost"], "1.234,5.6")
        end)

      assert has_element?(view, "#supplier-row-#{c.acme.uuid} input[value='1.234,5.6']")
      save(view)
      assert saved_costs(c.item) == %{c.acme.uuid => {"10", true}}
    end

    test "a zero price emptied by focus stays zero", %{conn: conn} = c do
      supplier_info!(c.item, c.acme, "0")
      view = open(conn, edit_url(c.item))
      add_supplier(view, c.birch)

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          put_field(params, ["supplier_rows", c.acme.uuid, "unit_cost"], "")
        end)

      save(view)
      assert {"0", true} = saved_costs(c.item)[c.acme.uuid]
    end

    test "a supplier deleted meanwhile is left out, and says so", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_supplier(view, c.acme)
      dropped = page(view)
      {:ok, _} = Catalogue.delete_supplier(c.acme)

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ @suppliers_gone
      save(view)
      assert saved_costs(c.item) == %{}
    end
  end

  # ── Location ─────────────────────────────────────────────────────────

  defp stage_move(view, target) do
    render_click(view, "open_location_picker", %{})
    view |> element("#location-tree-picker-search") |> render_hook("pick", %{"id" => target})
  end

  describe "a staged move" do
    setup :standard

    test "is still staged", %{conn: conn} = c do
      pine = fixture_category(c.catalogue, %{name: "Pine"})
      view = open(conn, edit_url(c.item))
      stage_move(view, "category:" <> pine.uuid)

      view = reconnect(conn, edit_url(c.item), page(view))

      assert Catalogue.get_item(c.item.uuid).category_uuid == c.category.uuid
      save(view)
      assert Catalogue.get_item(c.item.uuid).category_uuid == pine.uuid
    end

    test "to a place trashed meanwhile is dropped, and says so", %{conn: conn} = c do
      pine = fixture_category(c.catalogue, %{name: "Pine"})
      view = open(conn, edit_url(c.item))
      stage_move(view, "category:" <> pine.uuid)
      dropped = page(view)
      {:ok, _} = Catalogue.trash_category(pine)

      view = reconnect(conn, edit_url(c.item), dropped)

      assert render(view) =~ "That location no longer exists."
      save(view)
      assert Catalogue.get_item(c.item.uuid).category_uuid == c.category.uuid
    end
  end

  # ── Metadata fields ──────────────────────────────────────────────────

  defp saved_meta(item), do: Catalogue.get_item(item.uuid).data["meta"] || %{}

  describe "metadata fields" do
    setup :standard

    setup c do
      {:ok, item} =
        Catalogue.update_item(c.item, %{
          "data" => %{"meta" => %{"color" => "Oak", "width" => "8"}}
        })

      %{item: item}
    end

    test "one added and one removed, with what was typed", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      render_click(view, "add_meta_field", %{"key" => "finish"})
      render_click(view, "remove_meta_field", %{"key" => "width"})

      view =
        reconnect(conn, edit_url(c.item), page(view), &put_field(&1, ["meta", "finish"], "Matt"))

      save(view)
      assert saved_meta(c.item) == %{"color" => "Oak", "finish" => "Matt"}
    end

    test "all of them removed", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      for key <- ~w(color width), do: render_click(view, "remove_meta_field", %{"key" => key})

      view = reconnect(conn, edit_url(c.item), page(view))
      save(view)
      assert saved_meta(c.item) == %{}
    end

    test "one left blank by a save, then typed into with no connection", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      render_click(view, "add_meta_field", %{"key" => "finish"})
      view |> form("#item-form") |> render_submit(%{"save_action" => "stay"})
      assert has_element?(view, ~s([name="meta[finish]"]))
      refute Map.has_key?(saved_meta(c.item), "finish")

      view =
        reconnect(conn, edit_url(c.item), page(view), &put_field(&1, ["meta", "finish"], "Matt"))

      save(view)
      assert saved_meta(c.item)["finish"] == "Matt"
    end

    test "a field added elsewhere stays beside one added here", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      render_click(view, "add_meta_field", %{"key" => "finish"})
      dropped = page(view)

      {:ok, _} =
        Catalogue.update_item(c.item, %{
          "data" => %{"meta" => %{"color" => "Oak", "width" => "8", "depth" => "3"}}
        })

      view =
        reconnect(conn, edit_url(c.item), dropped, &put_field(&1, ["meta", "finish"], "Matt"))

      assert render(view) =~ @elsewhere
      save(view)

      assert saved_meta(c.item) ==
               %{"color" => "Oak", "width" => "8", "depth" => "3", "finish" => "Matt"}
    end

    test "a field nobody defined is not taken", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          params
          |> put_in(["recover", "staged"], JSON.encode!(%{"meta" => ~w(color width forged)}))
          |> put_field(["meta", "forged"], "x")
        end)

      save(view)
      assert saved_meta(c.item) == %{"color" => "Oak", "width" => "8"}
    end
  end

  # ── Dependencies ─────────────────────────────────────────────────────

  defp needs(_context) do
    screws = fixture_catalogue(%{name: "Screws"})

    items =
      for name <- ~w(short long glue), into: %{} do
        {String.to_atom(name), fixture_item(%{name: name, catalogue_uuid: screws.uuid})}
      end

    Map.put(items, :screws, screws)
  end

  defp put_needs!(item, needs) do
    {:ok, _} =
      Catalogue.put_item_dependencies(
        item,
        for({target, quantity} <- needs, do: %{target: {:item, target.uuid}, quantity: quantity})
      )
  end

  defp saved_needs(item) do
    for dependency <- Catalogue.list_item_dependencies(item),
        do: {dependency.target_item_uuid, Decimal.to_integer(dependency.quantity)}
  end

  defp add_need(view, target, quantity) do
    render_click(view, "dependency_open_picker", %{})
    send(view.pid, {TreePicker, "dependency-place-picker", "item:" <> target.uuid})
    render(view)
    render_submit(view, "dependency_picker_confirm", %{"picker" => %{"quantity" => quantity}})
  end

  defp type_quantity(params, target, quantity),
    do: put_field(params, ["dependencies", target.uuid, "quantity"], quantity)

  describe "dependencies" do
    setup [:standard, :needs]

    test "the first row added, with the quantity typed after the drop", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_need(view, c.short, "4")

      view =
        reconnect_rows(conn, edit_url(c.item), rows_page(view), &type_quantity(&1, c.short, "6"))

      assert saved_needs(c.item) == [], "a reconnect writes nothing"
      save(view)
      assert saved_needs(c.item) == [{c.short.uuid, 6}]
    end

    test "the last row removed", %{conn: conn} = c do
      put_needs!(c.item, [{c.short, 1}])
      view = open(conn, edit_url(c.item))
      render_click(view, "dependency_remove", %{"key" => c.short.uuid})

      view = reconnect_rows(conn, edit_url(c.item), rows_page(view))
      save(view)
      assert saved_needs(c.item) == []
    end

    test "the order the rows were dragged into, over two reconnects", %{conn: conn} = c do
      put_needs!(c.item, [{c.short, 1}, {c.long, 2}])
      view = open(conn, edit_url(c.item))
      add_need(view, c.glue, "3")
      order = [c.glue.uuid, c.long.uuid, c.short.uuid]
      render_hook(view, "dependency_reorder", %{"ordered_ids" => order})

      view = reconnect_rows(conn, edit_url(c.item), rows_page(view))
      view = reconnect_rows(conn, edit_url(c.item), rows_page(view))
      save(view)
      assert saved_needs(c.item) == [{c.glue.uuid, 3}, {c.long.uuid, 2}, {c.short.uuid, 1}]
    end

    test "a list changed elsewhere keeps that change beside the ones made here",
         %{conn: conn} = c do
      put_needs!(c.item, [{c.short, 1}, {c.long, 2}])
      view = open(conn, edit_url(c.item))
      render_click(view, "dependency_remove", %{"key" => c.long.uuid})
      dropped = rows_page(view)
      put_needs!(c.item, [{c.short, 9}, {c.long, 2}, {c.glue, 5}])

      view = reconnect_rows(conn, edit_url(c.item), dropped)

      assert render(view) =~ @elsewhere
      save(view)
      assert saved_needs(c.item) == [{c.short.uuid, 9}, {c.glue.uuid, 5}]
    end

    test "a list nobody touched here is read fresh, and nothing is said", %{conn: conn} = c do
      put_needs!(c.item, [{c.short, 1}])
      dropped = conn |> open(edit_url(c.item)) |> rows_page()
      put_needs!(c.item, [{c.short, 9}])

      view = reconnect_rows(conn, edit_url(c.item), dropped)

      refute render(view) =~ @elsewhere
      save(view)
      assert saved_needs(c.item) == [{c.short.uuid, 9}]
    end

    test "a target trashed meanwhile is left out, and says so", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_need(view, c.short, "4")
      dropped = rows_page(view)
      {:ok, _} = Catalogue.trash_item(c.short)

      view = reconnect_rows(conn, edit_url(c.item), dropped)

      assert render(view) =~ @dependencies_gone
      save(view)
      assert saved_needs(c.item) == []
    end

    test "what both forms have to say is said together", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_need(view, c.short, "4")
      add_supplier(view, c.acme)
      {rows, item_page} = {rows_page(view), page(view)}
      {:ok, _} = Catalogue.trash_item(c.short)
      {:ok, _} = Catalogue.delete_supplier(c.acme)

      view = reconnect_rows(conn, edit_url(c.item), rows)
      html = render_hook(view, "recover_item", item_page)

      assert html =~ @dependencies_gone
      assert html =~ @suppliers_gone
    end

    test "the item itself, and junk, are not taken", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      row = %{"key" => c.item.uuid, "kind" => "item", "quantity" => "1", "note" => ""}

      for draft <- [
            JSON.encode!([Map.put(row, "uuid", c.item.uuid)]),
            JSON.encode!([Map.put(row, "uuid", "no-uuid"), %{"kind" => "shell"}, 7]),
            JSON.encode!([%{row | "kind" => %{"a" => 1}} |> Map.put("uuid", c.short.uuid)]),
            "{",
            %{"a" => "b"}
          ] do
        render_hook(view, "recover_dependencies", %{
          "recover" => %{"base" => "[]", "draft" => draft},
          "dependencies" => "junk"
        })
      end

      save(view)
      assert saved_needs(c.item) == []
    end

    test "a page from before the rows carried their state", %{conn: conn} = c do
      put_needs!(c.item, [{c.short, 1}])
      dropped = conn |> open(edit_url(c.item)) |> rows_page() |> Map.delete("recover")

      view = reconnect_rows(conn, edit_url(c.item), dropped, &type_quantity(&1, c.short, "8"))
      save(view)
      assert saved_needs(c.item) == [{c.short.uuid, 8}]
    end
  end

  # ── Attribute sets ───────────────────────────────────────────────────

  if Code.ensure_loaded?(PhoenixKitEntities.Managed) do
    describe "attribute sets" do
      setup :standard

      setup c do
        AttributeSets.register_deletion_guard()
        PhoenixKit.Settings.update_setting("entities_enabled", "true")
        on_exit(fn -> PhoenixKit.Settings.update_setting("entities_enabled", "false") end)

        sets =
          for name <- ~w(colors trims), into: %{} do
            {:ok, set} = Catalogue.create_attribute_set(%{name: name})

            values =
              for label <- ~w(Red Blue) do
                {:ok, value} = Catalogue.create_attribute_set_value(set, %{label: label})
                value
              end

            {String.to_atom(name), {set, values}}
          end

        {:ok, _} = Catalogue.attach_attribute_set(c.item.uuid, elem(sets.colors, 0).uuid)
        sets
      end

      defp saved_sets(item) do
        for attachment <- Catalogue.list_attribute_set_attachments(item.uuid),
            do: {attachment.set_uuid, attachment.data["selected_value_slugs"] || []}
      end

      defp tick_value(view, set, value) do
        render_click(view, "toggle_value_selection", %{"set" => set.uuid, "key" => value.slug})
      end

      test "one added, ticked and dragged first", %{conn: conn} = c do
        {{colors, _}, {trims, [red, _]}} = {c.colors, c.trims}
        view = open(conn, edit_url(c.item))
        render_change(view, "attach_set", %{"attach_set_uuid" => trims.uuid})
        tick_value(view, trims, red)
        render_hook(view, "reorder_staged_sets", %{"ordered_ids" => [trims.uuid, colors.uuid]})

        view = reconnect(conn, edit_url(c.item), page(view))

        assert saved_sets(c.item) == [{colors.uuid, []}], "a reconnect writes nothing"
        assert has_element?(view, "#staged-set-rows")
        save(view)
        assert saved_sets(c.item) == [{trims.uuid, [red.slug]}, {colors.uuid, []}]
      end

      test "the only one removed", %{conn: conn} = c do
        {colors, _} = c.colors
        view = open(conn, edit_url(c.item))
        render_click(view, "detach_set", %{"uuid" => colors.uuid})

        view = reconnect(conn, edit_url(c.item), page(view))
        save(view)
        assert saved_sets(c.item) == []
      end

      test "ticks made here stay beside a set added elsewhere", %{conn: conn} = c do
        {{colors, [_, blue]}, {trims, _}} = {c.colors, c.trims}
        view = open(conn, edit_url(c.item))
        tick_value(view, colors, blue)
        dropped = page(view)
        {:ok, _} = Catalogue.attach_attribute_set(c.item.uuid, trims.uuid)

        view = reconnect(conn, edit_url(c.item), dropped)

        assert render(view) =~ @elsewhere
        save(view)
        assert saved_sets(c.item) == [{colors.uuid, [blue.slug]}, {trims.uuid, []}]
      end

      test "one archived meanwhile is left out, and says so", %{conn: conn} = c do
        {{colors, _}, {trims, _}} = {c.colors, c.trims}
        view = open(conn, edit_url(c.item))
        render_change(view, "attach_set", %{"attach_set_uuid" => trims.uuid})
        dropped = page(view)
        {:ok, _} = Catalogue.archive_attribute_set(trims)

        view = reconnect(conn, edit_url(c.item), dropped)

        assert render(view) =~ @sets_gone
        save(view)
        assert saved_sets(c.item) == [{colors.uuid, []}]
      end

      test "a forged value is not ticked", %{conn: conn} = c do
        {colors, _} = c.colors
        view = open(conn, edit_url(c.item))

        view =
          reconnect(conn, edit_url(c.item), page(view), fn params ->
            forged = %{"sets" => [colors.uuid], "ticked" => %{colors.uuid => ["forged"]}}
            put_in(params, ["recover", "staged"], JSON.encode!(forged))
          end)

        assert render(view) =~ @sets_gone
        save(view)
        assert saved_sets(c.item) == [{colors.uuid, []}]
      end
    end
  end

  # ── The payload itself ───────────────────────────────────────────────

  describe "the payload" do
    setup :standard

    test "the form names its recovery event", %{conn: conn} = c do
      assert recovery_event(render(open(conn, edit_url(c.item)))) == "recover_item"
    end

    test "from a page without the base, only the fields come back", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_supplier(view, c.acme)

      view =
        reconnect(conn, edit_url(c.item), page(view), fn params ->
          params |> Map.delete("recover") |> put_field(["item", "name"], "Renamed")
        end)

      save(view)
      assert Catalogue.get_item(c.item.uuid).name == "Renamed"
      assert saved_costs(c.item) == %{}
    end

    test "a mangled base or draft does not crash the form", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))

      for recover <- [
            %{"base" => "{", "draft" => "[]"},
            %{"base" => ~s({"rules":{},"suppliers":{}}), "draft" => ~s({"adds":{},"values":[1]})},
            %{"base" => ~s({"rules":{},"suppliers":{}}), "location" => %{"a" => "b"}},
            %{
              "base" => ~s({"rules":{},"suppliers":{},"staged":{"sets":[],"meta":[]}}),
              "staged" => ~s({"sets":[1,{}],"ticked":{"x":{"a":1}},"meta":[[],"color"]})
            },
            %{"base" => ~s({"rules":{},"suppliers":{},"staged":[]}), "staged" => "[1"},
            "junk"
          ] do
        render_hook(view, "recover_item", %{"recover" => recover, "rule_order" => "junk"})
      end

      assert has_element?(view, "#item-form")
    end

    test "none of it reaches the item's data", %{conn: conn} = c do
      view = open(conn, edit_url(c.item))
      add_supplier(view, c.acme)
      view = reconnect(conn, edit_url(c.item), page(view))
      save(view)

      data = inspect(Catalogue.get_item(c.item.uuid).data)
      refute data =~ "recover"
      refute data =~ "rule_"
    end
  end
end
