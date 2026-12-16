defmodule PhoenixKitCatalogue.Import.Pro100RoundtripTest do
  use ExUnit.Case, async: true
  alias PhoenixKitCatalogue.Export.Pro100
  alias PhoenixKitCatalogue.Import.{Matcher, Pro100Parser, Pro100Plan}
  alias PhoenixKitCatalogue.Schemas.Item

  defp fixture(name),
    do: File.read!(Path.join([__DIR__, "..", "..", "support", "fixtures", "pro100", name]))

  # Rebuild item maps from parsed rows the way Pro100Plan would persist them.
  defp to_item(row) do
    %{
      name: row.name,
      sku: row.id,
      base_price: row.base_price,
      unit: "piece",
      catalogue: nil,
      data: %{"pro100" => Map.put(row.service, "format", Atom.to_string(row.format))}
    }
  end

  test "materials keep every unit when a different admin imports the file" do
    locales = Gettext.known_locales(PhoenixKitCatalogue.Gettext)
    units = Item.allowed_units()

    items =
      Enum.with_index(units, 1)
      |> Enum.map(fn {unit, id} ->
        %Item{name: unit, sku: Integer.to_string(id), unit: unit, base_price: Decimal.new("1")}
      end)

    for source <- locales do
      {_, data, _} =
        Gettext.with_locale(PhoenixKitCatalogue.Gettext, source, fn ->
          Pro100.render(:materials, %{items: items, index: 1})
        end)

      assert {:ok, rows} = Pro100Parser.parse(IO.iodata_to_binary(data), :materials)

      for target <- locales do
        plan =
          Gettext.with_locale(PhoenixKitCatalogue.Gettext, target, fn ->
            Pro100Plan.build(rows, Matcher.index([]), nil)
          end)

        assert Enum.map(plan.creates, & &1.attrs[:unit]) == units,
               "Units changed importing #{source} materials in #{target}"
      end
    end
  end

  test "furniture round-trips byte-identically except the header index" do
    original = fixture("furniture_8.txt")
    {:ok, rows} = Pro100Parser.parse(original, :furniture)
    items = Enum.map(rows, &to_item/1)

    {_name, iodata, _mime} =
      Pro100.render(:furniture, %{
        items: items,
        index: 1_111_111_111,
        catalogues: [],
        prefix_catalogue: false
      })

    produced = IO.iodata_to_binary(iodata)

    # Compare body (everything after the first CRLF) byte-for-byte.
    body = fn bin -> bin |> String.split("\r\n", parts: 2) |> List.last() end
    # Strip BOM from the original for the body comparison.
    original_nobom = String.replace_prefix(original, <<0xEF, 0xBB, 0xBF>>, "")
    assert body.(produced) == body.(original_nobom)
  end
end
