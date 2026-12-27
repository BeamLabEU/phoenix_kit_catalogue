defmodule PhoenixKitCatalogue.Export.ListExportItemsTest do
  use PhoenixKitCatalogue.DataCase, async: false

  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Export

  # Category positions restart under every parent: a root category and a
  # subcategory can both sit at position 0. Their items must not interleave.
  test "a category's items stay together when two categories share a position" do
    {:ok, cat} = Catalogue.create_catalogue(%{name: "Export order"})
    {:ok, root_a} = Catalogue.create_category(%{name: "A", catalogue_uuid: cat.uuid})
    {:ok, parent} = Catalogue.create_category(%{name: "P", catalogue_uuid: cat.uuid})

    {:ok, sub_b} =
      Catalogue.create_category(%{name: "B", catalogue_uuid: cat.uuid, parent_uuid: parent.uuid})

    assert root_a.position == sub_b.position

    for n <- 0..2, category <- [root_a, sub_b] do
      {:ok, _} =
        Catalogue.create_item(%{
          name: "#{category.name}#{n}",
          catalogue_uuid: cat.uuid,
          category_uuid: category.uuid
        })
    end

    categories =
      cat.uuid |> List.wrap() |> Export.list_export_items() |> Enum.map(& &1.category.name)

    assert categories |> Enum.chunk_by(& &1) |> length() == 2

    # The other listings in category order, and the search, keep them so too.
    for items <- [
          Catalogue.list_items_for_catalogue(cat.uuid),
          Catalogue.list_items(),
          Catalogue.search_items("", catalogue_uuids: [cat.uuid])
        ] do
      names = for item <- items, item.catalogue_uuid == cat.uuid, do: item.category.name
      assert [[_, _, _], [_, _, _]] = Enum.chunk_by(names, & &1)
    end
  end
end
