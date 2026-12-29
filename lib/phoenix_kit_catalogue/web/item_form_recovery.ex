defmodule PhoenixKitCatalogue.Web.ItemFormRecovery do
  @moduledoc """
  What the item form keeps only in the LiveView's memory (smart rules, the
  staged supplier changes, the staged move), carried in the form itself so
  a reconnect gives it back.

  A reconnect mounts a new process from the database, and LiveView sends
  the fields the old page still shows to the form's `phx-auto-recover`
  event. The visible controls carry what was typed or ticked while the
  connection was down; three hidden fields carry the rest:

    * `recover[base]` — what the person started from (`base/1`);
    * `recover[draft]` — the staged supplier changes (`draft/2`);
    * `recover[location]` — the staged place.

  `restore/2` puts back only what differs from the base, so anything the
  person did not touch is read fresh from the database. Where they did
  touch it, the page wins, and a change made elsewhere meanwhile is
  reported. Nothing is written here: Save does that.

  Everything in the payload comes from the browser, so each value goes
  through the same gates as the event that would have staged it.
  """

  alias PhoenixKit.Utils.Number
  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Schemas.CatalogueRule
  alias PhoenixKitCatalogue.Web.ItemLocation
  alias PhoenixKitCatalogue.Web.SupplierDraft

  @value_keys ~w(unit_cost currency supplier_sku lead_time_days min_order_qty cost_unit pack_size)
  @number_keys ~w(unit_cost lead_time_days min_order_qty pack_size value)

  @type dropped :: :rules | :suppliers | :location
  @type result :: %{
          assigns: keyword(),
          base: map(),
          redraw: [String.t()],
          dropped: [dropped()],
          changed_elsewhere?: boolean()
        }

  # ── What the page carries ────────────────────────────────────────────

  @doc """
  What the form holds as loaded from the database: call it while the
  staged rules are the saved ones (at mount, and after a full save).
  """
  @spec base(map()) :: map()
  def base(assigns) do
    %{
      "rules" => %{
        "rows" => assigns.rule_candidate_order,
        "on" => rules_state(assigns.working_rules)
      },
      "suppliers" => Map.new(assigns.supplier_infos, &{&1.supplier_uuid, saved_row(&1)}),
      "primary" => saved_primary(assigns.supplier_infos),
      "location" => assigns.location_current
    }
  end

  @doc """
  The base after the item's supplier rows changed elsewhere: a row the
  person has nothing typed or staged for now shows the new values, so it
  is what they start from. A row with staged values still shows the old
  ones and keeps its old base.
  """
  @spec rebase_suppliers(map(), map()) :: map()
  def rebase_suppliers(base, %{supplier_infos: infos, supplier_draft: draft}) do
    rows =
      Enum.reduce(infos, base["suppliers"], fn info, rows ->
        supplier_uuid = info.supplier_uuid

        if Map.has_key?(draft.values, supplier_uuid) or Map.has_key?(draft.custom, supplier_uuid),
          do: rows,
          else: Map.put(rows, supplier_uuid, saved_row(info))
      end)

    primary = if draft.primary, do: base["primary"], else: saved_primary(infos)

    %{base | "suppliers" => rows, "primary" => primary}
  end

  @doc "The staged supplier changes, with the price each row shows."
  @spec draft(SupplierDraft.t(), [map()]) :: map()
  def draft(%SupplierDraft{} = draft, rows) do
    %{
      "adds" => draft.adds,
      "removed" => draft.removed,
      "primary" => draft.primary,
      "values" => draft.values,
      "custom" => draft.custom,
      "shown" => Map.new(rows, &{&1.key, &1.unit_cost})
    }
  end

  # ── Restoring ────────────────────────────────────────────────────────

  @doc """
  Reads the recovery payload against the freshly mounted `assigns`.
  `:none` when the page sent no base: one rendered before these fields
  existed, or a mangled one.
  """
  @spec restore(map(), map()) :: {:ok, result()} | :none
  def restore(assigns, %{"recover" => %{} = recover} = params) do
    case decode(recover["base"]) do
      %{"rules" => %{}, "suppliers" => %{}} = loaded ->
        fresh = base(assigns)

        result = %{assigns: [], base: fresh, redraw: [], dropped: [], changed_elsewhere?: false}

        result =
          result
          |> restore_rules(assigns, params, loaded, fresh)
          |> restore_suppliers(assigns, params, loaded, fresh)
          |> restore_location(assigns, recover["location"], loaded, fresh)

        {:ok, %{result | redraw: redrawn(Map.merge(assigns, Map.new(result.assigns)), params)}}

      _ ->
        :none
    end
  end

  def restore(_assigns, _params), do: :none

  # ── Smart rules ──────────────────────────────────────────────────────

  # The rules are saved as a whole set, so they are taken as a whole set:
  # the rows the old page listed, in its order.
  defp restore_rules(result, %{catalogue_kind: "smart"} = assigns, params, loaded, fresh) do
    page = strings(params["rule_order"])
    screen = screen_rules(params, page)
    screen_state = rules_state(Map.new(screen))
    checked = Enum.map(screen, &elem(&1, 0))

    if rules_differ?(loaded["rules"], page, screen_state, checked) do
      candidates = MapSet.new(assigns.rule_candidates, & &1.uuid)
      {listed, gone} = Enum.split_with(page, &MapSet.member?(candidates, &1))
      here = Map.take(Map.new(screen), listed)
      started = loaded["rules"]["on"] || %{}

      # A rule for a catalogue trashed meanwhile is saved with the others, as
      # it is without a reconnect. Only an untick takes it out.
      unticked = Enum.filter(gone, &(Map.has_key?(started, &1) and &1 not in checked))
      working = assigns.working_rules |> Map.drop(listed ++ unticked) |> Map.merge(here)
      lost? = Enum.any?(gone, &(&1 in checked and screen_state[&1] != started[&1]))

      order = page ++ Enum.reject(assigns.rule_candidate_order, &(&1 in page))

      db_state = Map.take(fresh["rules"]["on"], page)
      db_order = Enum.filter(fresh["rules"]["rows"], &Map.has_key?(db_state, &1))

      elsewhere? =
        rules_differ?(loaded["rules"], page, db_state, db_order) and
          (db_state != screen_state or
             in_common(db_order, checked) != in_common(checked, db_order))

      result
      |> put_assigns(working_rules: working, rule_candidate_order: order)
      |> keep_base("rules", loaded)
      |> drop_note(:rules, lost?)
      |> elsewhere(elsewhere?)
    else
      result
    end
  end

  defp restore_rules(result, _assigns, _params, _loaded, _fresh), do: result

  defp screen_rules(params, page) do
    on = map(params["rule_on"])
    values = map(params["rule_value"])
    shown = map(params["rule_shown"])
    units = map(params["rule_unit"])

    for uuid <- page, Map.has_key?(on, uuid) do
      unit = if units[uuid] in CatalogueRule.allowed_units(), do: units[uuid], else: "percent"
      {uuid, %{value: decimal(typed(values[uuid], shown[uuid])), unit: unit}}
    end
  end

  defp rules_state(rules) do
    Map.new(rules, fn {uuid, %{value: value, unit: unit}} ->
      {uuid, [decimal_text(value), unit]}
    end)
  end

  # Whether a set of rules is not the one the person started from, looking
  # at the rows their page listed. Order counts between checked rows only:
  # that is all a save keeps.
  defp rules_differ?(loaded, page, state, order) do
    loaded_state = Map.take(loaded["on"] || %{}, page)

    loaded_order =
      Enum.filter(strings(loaded["rows"]), &Map.has_key?(loaded_state, &1))

    loaded_state != state or in_common(loaded_order, order) != in_common(order, loaded_order)
  end

  defp in_common(list, other), do: Enum.filter(list, &(&1 in other))

  # ── Fields drawn anew ────────────────────────────────────────────────

  # LiveView leaves a focused field as it is, so a field that no longer holds
  # what the server does needs a new id. Only those: the others keep their
  # cursor.
  defp redrawn(assigns, params) do
    shown = map(params["rule_shown"])
    staged = map(decode(params["recover"]["draft"]))
    typed_rows = map(params["supplier_rows"])

    values =
      for {uuid, raw} <- map(params["rule_value"]),
          differs?(
            "value",
            typed(raw, shown[uuid]),
            get_in(assigns.working_rules, [uuid, :value])
          ),
          do: "rule_value:" <> uuid

    units =
      for {uuid, unit} <- map(params["rule_unit"]),
          unit != get_in(assigns.working_rules, [uuid, :unit]),
          do: "rule_unit:" <> uuid

    rows =
      SupplierDraft.rows(assigns.supplier_draft, assigns.supplier_infos, assigns.all_suppliers)

    suppliers =
      for row <- rows,
          {key, now} <- [{"unit_cost", row.unit_cost}, {"currency", row.currency}],
          page <- [map(typed_rows[row.key])],
          Map.has_key?(page, key),
          differs?(key, typed(page[key], map(staged["shown"])[row.key]), now),
          do: "#{key}:#{row.key}"

    values ++ units ++ suppliers
  end

  defp differs?(key, one, other), do: canonical(key, one) != canonical(key, other)

  # ── Suppliers ────────────────────────────────────────────────────────

  # The draft is already a list of changes, so only the changes go back:
  # a row nobody touched reads fresh.
  defp restore_suppliers(result, assigns, params, loaded, fresh) do
    page = page_draft(params, map(decode(params["recover"]["draft"])))
    changes = supplier_changes(page, loaded)

    if changes == %{adds: [], removed: [], primary: nil, values: %{}, custom: %{}} do
      result
    else
      {draft, dropped?} = replay(assigns, changes)

      touched =
        Enum.uniq(changes.adds ++ Map.keys(changes.values) ++ Map.keys(changes.custom))

      base_rows = keep_started(result.base["suppliers"], loaded["suppliers"], touched)

      primary = if changes.primary, do: loaded["primary"], else: fresh["primary"]

      elsewhere? =
        canonical_rows(fresh["suppliers"]) != canonical_rows(loaded["suppliers"]) or
          fresh["primary"] != loaded["primary"]

      %{result | base: %{result.base | "suppliers" => base_rows, "primary" => primary}}
      |> put_assigns(supplier_draft: draft)
      |> drop_note(:suppliers, dropped?)
      |> elsewhere(elsewhere?)
    end
  end

  # A row the person changed is compared with what they started from; the
  # others with what the server has now.
  defp keep_started(fresh, loaded, touched) do
    fresh
    |> Map.drop(touched)
    |> Map.merge(Map.take(loaded, touched))
  end

  # The staged values under what the visible inputs say now.
  defp page_draft(params, staged) do
    typed = map(params["supplier_rows"])
    shown = map(staged["shown"])
    values = map(staged["values"])

    values =
      Enum.reduce(typed, values, fn {supplier_uuid, row}, values ->
        row =
          case map(row) do
            %{"unit_cost" => cost} = row ->
              %{row | "unit_cost" => typed(cost, shown[supplier_uuid])}

            row ->
              row
          end

        Map.update(values, supplier_uuid, row, &Map.merge(map(&1), row))
      end)

    Map.put(staged, "values", values)
  end

  defp supplier_changes(page, loaded) do
    values =
      for {supplier_uuid, row} <- map(page["values"]),
          is_binary(supplier_uuid),
          changed = changed_values(supplier_uuid, row, loaded),
          changed != %{},
          into: %{},
          do: {supplier_uuid, changed}

    custom =
      for {supplier_uuid, fields} <- map(page["custom"]),
          is_binary(supplier_uuid) and is_map(fields),
          fields != (get_in(loaded, ["suppliers", supplier_uuid, "custom"]) || %{}),
          into: %{},
          do: {supplier_uuid, fields}

    primary = page["primary"]

    %{
      adds: strings(page["adds"]),
      removed: strings(page["removed"]),
      primary: if(is_binary(primary) and primary != loaded["primary"], do: primary),
      values: values,
      custom: custom
    }
  end

  defp changed_values(supplier_uuid, row, loaded) do
    before = get_in(loaded, ["suppliers", supplier_uuid, "values"]) || %{}

    for {key, value} <- map(row),
        key in @value_keys,
        canonical(key, value) != canonical(key, before[key]),
        into: %{},
        do: {key, text(value)}
  end

  # The changes made again, on the rows the item has now, through the same
  # gates as the events. `true` beside the draft when some had to be left out.
  defp replay(assigns, changes) do
    infos = assigns.supplier_infos
    saved = MapSet.new(infos, & &1.supplier_uuid)
    addable = for s <- assigns.all_suppliers, not MapSet.member?(saved, s.uuid), do: s.uuid

    # A supplier someone else added meanwhile has its row: what was typed
    # for the staged one goes on it.
    draft =
      changes.adds
      |> Enum.reject(&MapSet.member?(saved, &1))
      |> Enum.reduce(assigns.supplier_draft, &SupplierDraft.add(&2, &1, addable))

    draft = Enum.reduce(changes.removed, draft, &SupplierDraft.remove(&2, &1, infos))

    editable? = fn draft, supplier_uuid ->
      supplier_uuid in draft.adds or
        (MapSet.member?(saved, supplier_uuid) and supplier_uuid not in draft.removed)
    end

    draft = SupplierDraft.put_values(draft, changes.values, infos)
    keys = MapSet.new(assigns.supplier_fields, & &1["key"])

    draft =
      Enum.reduce(changes.custom, draft, fn {supplier_uuid, fields}, draft ->
        SupplierDraft.put_details(
          draft,
          supplier_uuid,
          Map.get(draft.values, supplier_uuid, %{}),
          Map.filter(fields, fn {key, _} -> MapSet.member?(keys, key) end),
          infos
        )
      end)

    draft =
      if changes.primary,
        do: SupplierDraft.make_primary(draft, changes.primary, infos),
        else: draft

    lost_rows =
      Enum.uniq(changes.adds ++ Map.keys(changes.values) ++ Map.keys(changes.custom))
      |> Enum.reject(&(&1 in changes.removed or editable?.(draft, &1)))

    lost_primary? = changes.primary != nil and draft.primary != changes.primary

    {draft, lost_rows != [] or lost_primary?}
  end

  defp saved_row(info) do
    %{
      "values" => Map.new(@value_keys, &{&1, text(Map.get(info, String.to_existing_atom(&1)))}),
      "custom" => Catalogue.supplier_field_values(info)
    }
  end

  defp saved_primary(infos), do: Enum.find_value(infos, &(&1.is_primary && &1.supplier_uuid))

  defp canonical_rows(rows) do
    Map.new(rows, fn {supplier_uuid, row} ->
      values = Map.new(row["values"], fn {key, value} -> {key, canonical(key, value)} end)
      {supplier_uuid, {values, row["custom"]}}
    end)
  end

  # "5", "5.00" and Decimal 5 are one price; "eur" and "EUR" one currency.
  # Text that is no number stays as typed, so it goes back and shows as
  # the error it is.
  defp canonical(key, value) when key in @number_keys do
    case decimal(text(value)) do
      nil -> text(value)
      number -> decimal_text(number)
    end
  end

  defp canonical("currency", value), do: value |> text() |> String.upcase()
  defp canonical(_key, value), do: text(value)

  # ── Location ─────────────────────────────────────────────────────────

  defp restore_location(result, assigns, target, loaded, fresh)
       when is_binary(target) and target != "" do
    if target == assigns.location_current do
      result
    else
      tree = ItemLocation.tree(assigns.catalogue_kind, assigns[:current_locale])

      result =
        if ItemLocation.member?(tree, target) do
          put_assigns(result,
            location_target: target,
            location_target_path: ItemLocation.path_in(tree, target)
          )
        else
          drop_note(result, :location, true)
        end

      result
      |> keep_base("location", loaded)
      |> elsewhere(fresh["location"] != loaded["location"])
    end
  end

  defp restore_location(result, _assigns, _target, _loaded, _fresh), do: result

  # ── Plumbing ─────────────────────────────────────────────────────────

  defp put_assigns(result, assigns), do: %{result | assigns: result.assigns ++ assigns}

  # What was changed keeps the base it was changed from, so a second
  # reconnect still knows both that and what happened elsewhere.
  defp keep_base(result, key, loaded), do: put_in(result.base[key], loaded[key])

  defp drop_note(result, what, true), do: %{result | dropped: result.dropped ++ [what]}
  defp drop_note(result, _what, false), do: result

  defp elsewhere(result, elsewhere?),
    do: %{result | changed_elsewhere?: result.changed_elsewhere? or elsewhere?}

  # A field cleared by `data-pk-zero-clear` (a zero empties on focus and
  # comes back on blur) still says zero.
  defp typed("", shown) when is_binary(shown) do
    case decimal(shown) do
      %Decimal{coef: 0} -> shown
      _ -> ""
    end
  end

  defp typed(value, _shown), do: value

  defp decimal(value) when is_binary(value) do
    case Number.parse_decimal(value) do
      {:ok, decimal} -> decimal
      {:error, _reason} -> nil
    end
  end

  defp decimal(_value), do: nil

  defp decimal_text(nil), do: nil

  defp decimal_text(%Decimal{} = value),
    do: value |> Decimal.normalize() |> Decimal.to_string(:normal)

  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(%Decimal{} = value), do: decimal_text(value)
  defp text(value) when is_integer(value), do: Integer.to_string(value)
  defp text(_value), do: ""

  defp decode(json) when is_binary(json) do
    case JSON.decode(json) do
      {:ok, value} -> value
      {:error, _reason} -> nil
    end
  end

  defp decode(_json), do: nil

  defp map(%{} = map), do: map
  defp map(_other), do: %{}

  defp strings(list) when is_list(list), do: list |> Enum.filter(&is_binary/1) |> Enum.uniq()
  defp strings(_other), do: []
end
