defmodule PhoenixKitCatalogue.Web.HeaderTrailTest do
  @moduledoc """
  The admin header's trail on every page under the module: the section
  is `Catalogues`, the crumbs are every level between, the title is the
  page. An edit page shows the trail of the level page it was opened from
  and ends in the record's name; "Edit <name>" is its browser tab's title,
  read out in place of the name. The trail never loses a level.
  """
  use PhoenixKitCatalogue.LiveCase

  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Web.HeaderTrail

  @base "/en/admin/catalogues"

  # The bar's markup only — the body repeats the same names in its own
  # links and pickers.
  defp header(html) do
    html |> String.split("<header", parts: 2) |> Enum.at(1) |> String.split("</header>") |> hd()
  end

  defp section_link, do: ~s(href="#{@base}")
  defp detail_link(catalogue), do: ~s(href="#{@base}/#{catalogue.uuid}")

  defp browse_link(catalogue, category),
    do: ~s(href="#{@base}/#{catalogue.uuid}?category=#{category.uuid}")

  # The bar's last element is `#pk-header-title`, whatever classes core gives
  # it and in whatever order it writes the attributes. A page titled by
  # itself renders one plain span.
  defp title(label) do
    ~r{<span\s(?=[^>]*id="pk-header-title")(?![^>]*aria-hidden)[^>]*>#{label}</span>}
  end

  # An edit page whose record has a page of its own: the name is one link
  # there, named "Edit <name>" for a screen reader.
  defp heading_link(name, path) do
    ~r{<a\s(?=[^>]*id="pk-header-title")(?=[^>]*href="#{Regex.escape(path)}")(?=[^>]*aria-label="Edit #{name}")[^>]*>#{name}</a>}
  end

  # An edit page whose record has no other page: the name is text, hidden
  # from a screen reader, which hears "Edit <name>" in its place.
  defp heading_text(name) do
    ~r{<span\s(?=[^>]*id="pk-header-title")(?=[^>]*aria-hidden="true")[^>]*>#{name}</span>\s*<span class="sr-only">Edit #{name}</span>}
  end

  # The browser tab: the `<title>` core's layout writes from `page_title`.
  defp tab_title(html) do
    [_, title] = Regex.run(~r{<title data-default="[^"]*">\s*(.*?)\s*</title>}s, html)
    title
  end

  defp position(html, %Regex{} = needle) do
    case Regex.run(needle, html, return: :index) do
      [{pos, _len} | _] -> pos
      nil -> :nomatch
    end
  end

  defp position(html, needle) when is_binary(needle) do
    case :binary.match(html, needle) do
      {pos, _len} -> pos
      :nomatch -> :nomatch
    end
  end

  defp assert_in_order(html, needles) do
    positions =
      Enum.map(needles, fn needle ->
        pos = position(html, needle)
        assert pos != :nomatch, "expected #{inspect(needle)} in the header"
        pos
      end)

    assert positions == Enum.sort(positions),
           "expected the trail in order #{inspect(needles)}"
  end

  defp nested_place do
    catalogue = fixture_catalogue(%{name: "Kitchen HT"})
    parent = fixture_category(catalogue, %{name: "Doors HT"})
    child = fixture_category(catalogue, %{name: "Hinges HT", parent_uuid: parent.uuid})
    {catalogue, parent, child}
  end

  describe "HeaderTrail.place_crumbs/3" do
    test "walks catalogue → ancestors → category, each linking to its level" do
      {catalogue, parent, child} = nested_place()

      assert [
               %{label: "Kitchen HT", path: cat_path},
               %{label: "Doors HT", path: parent_path},
               %{label: "Hinges HT", path: child_path}
             ] = HeaderTrail.place_crumbs(catalogue, child, nil)

      assert cat_path =~ "/admin/catalogues/#{catalogue.uuid}"
      assert parent_path =~ "?category=#{parent.uuid}"
      assert child_path =~ "?category=#{child.uuid}"

      # A category uuid does the same lookup; a missing one leaves the catalogue.
      assert length(HeaderTrail.place_crumbs(catalogue, child.uuid, nil)) == 3
      assert [%{label: "Kitchen HT"}] = HeaderTrail.place_crumbs(catalogue, nil, nil)

      assert [%{label: "Kitchen HT"}] =
               HeaderTrail.place_crumbs(catalogue, UUIDv7.generate(), nil)

      assert HeaderTrail.place_crumbs(nil, child, nil) == []

      # A category of another catalogue is never drawn under this one.
      other = fixture_catalogue(%{name: "Elsewhere HT"})
      assert [%{label: "Elsewhere HT"}] = HeaderTrail.place_crumbs(other, child, nil)
    end
  end

  describe "HeaderTrail.assign_edit/4" do
    defp edit_assigns(name, crumbs, path) do
      %Phoenix.LiveView.Socket{}
      |> HeaderTrail.assign_edit(name, crumbs, path)
      |> Map.fetch!(:assigns)
    end

    test "the tab says Edit <name>, the bar the name, linked to the record's page" do
      crumbs = [%{label: "Kitchen", path: "/k"}]

      assert %{
               page_title: "Edit Hinge 90",
               page_heading: "Hinge 90",
               page_heading_path: "/k/hinge",
               page_crumbs: ^crumbs
             } = edit_assigns("  Hinge 90 ", crumbs, "/k/hinge")
    end

    test "a blank name is Untitled in both, never an empty Edit" do
      for blank <- [nil, "", "   "] do
        assert %{page_title: "Edit Untitled", page_heading: "Untitled", page_heading_path: nil} =
                 edit_assigns(blank, [], nil)
      end
    end

    test "the titles follow the admin's language" do
      previous = Gettext.get_locale(PhoenixKitCatalogue.Gettext)
      on_exit(fn -> Gettext.put_locale(PhoenixKitCatalogue.Gettext, previous) end)
      Gettext.put_locale(PhoenixKitCatalogue.Gettext, "et")

      assert %{page_title: "Muuda: Hing", page_heading: "Hing"} = edit_assigns("Hing", [], nil)
      assert %{page_title: "Muuda: Nimetu", page_heading: "Nimetu"} = edit_assigns(nil, [], nil)
    end
  end

  describe "item form" do
    test "edit: Catalogues / catalogue / category chain / the item's name", %{conn: conn} do
      {catalogue, parent, child} = nested_place()

      item =
        fixture_item(%{
          name: "Hinge 90 HT",
          catalogue_uuid: catalogue.uuid,
          category_uuid: child.uuid
        })

      {:ok, _view, html} = live(conn, "#{@base}/items/#{item.uuid}/edit")
      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        detail_link(catalogue),
        browse_link(catalogue, parent),
        browse_link(catalogue, child),
        heading_text("Hinge 90 HT")
      ])

      # The name is there once: the old record crumb before an "Edit" title
      # is gone. An item has no page besides this form, so it is not a link.
      assert length(String.split(bar, ">Hinge 90 HT<")) == 2
      refute bar =~ ~r{<a\s[^>]*id="pk-header-title"}
      assert tab_title(html) == "Edit Hinge 90 HT"
    end

    test "edit: a stay-save that renames the item renames the bar and the tab", %{conn: conn} do
      catalogue = fixture_catalogue(%{name: "Rename HT"})
      item = fixture_item(%{name: "Before HT", catalogue_uuid: catalogue.uuid})

      {:ok, view, _html} = live(conn, "#{@base}/items/#{item.uuid}/edit")

      view
      |> form("#item-form", %{"item" => %{"name" => "After HT"}})
      |> render_submit(%{"save_action" => "stay"})

      bar = view |> render() |> header()

      assert position(bar, heading_text("After HT")) != :nomatch
      refute bar =~ "Before HT"
      assert page_title(view) =~ "Edit After HT"
    end

    test "new from a category: the chain down to that category, titled New item", %{conn: conn} do
      {catalogue, parent, child} = nested_place()

      {:ok, _view, html} =
        live(conn, "#{@base}/#{catalogue.uuid}/items/new?category=#{child.uuid}")

      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        detail_link(catalogue),
        browse_link(catalogue, parent),
        browse_link(catalogue, child),
        title("New item")
      ])
    end

    test "new at the catalogue root: only the catalogue crumb", %{conn: conn} do
      catalogue = fixture_catalogue(%{name: "Root only HT"})

      {:ok, _view, html} = live(conn, "#{@base}/#{catalogue.uuid}/items/new")
      bar = header(html)

      assert_in_order(bar, [section_link(), detail_link(catalogue), title("New item")])
      refute bar =~ "?category="
    end
  end

  describe "category form" do
    test "edit: the chain down to the parent, then the category linking to its level", %{
      conn: conn
    } do
      {catalogue, parent, child} = nested_place()

      {:ok, _view, html} = live(conn, "#{@base}/categories/#{child.uuid}/edit")
      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        detail_link(catalogue),
        browse_link(catalogue, parent),
        heading_link("Hinges HT", "#{@base}/#{catalogue.uuid}?category=#{child.uuid}")
      ])

      # The category is the title, not also a crumb before it.
      assert length(String.split(bar, browse_link(catalogue, child))) == 2
      assert tab_title(html) == "Edit Hinges HT"
    end

    test "a restored branch starts at the catalogue when its parent is still trashed", %{
      conn: conn
    } do
      {catalogue, root, parent} = nested_place()
      child = fixture_category(catalogue, %{name: "Restored HT", parent_uuid: parent.uuid})

      {:ok, _} = Catalogue.trash_category(parent)
      {:ok, _} = Catalogue.restore_category(child)

      {:ok, _view, html} = live(conn, "#{@base}/categories/#{child.uuid}/edit")
      bar = header(html)

      assert_in_order(bar, [
        detail_link(catalogue),
        heading_link("Restored HT", "#{@base}/#{catalogue.uuid}?category=#{child.uuid}")
      ])

      refute bar =~ browse_link(catalogue, parent)
      refute bar =~ browse_link(catalogue, root)

      # An item in that category still gets a link to the live part of the branch.
      assert [%{label: "Kitchen HT"}, %{label: "Restored HT"}] =
               HeaderTrail.place_crumbs(catalogue, child.uuid, nil)
    end

    test "edit at the top level: only the catalogue crumb before the name", %{conn: conn} do
      {catalogue, parent, _child} = nested_place()

      {:ok, _view, html} = live(conn, "#{@base}/categories/#{parent.uuid}/edit")
      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        detail_link(catalogue),
        heading_link("Doors HT", "#{@base}/#{catalogue.uuid}?category=#{parent.uuid}")
      ])

      refute bar =~ "Hinges HT"
    end

    test "edit: a stay-save that renames the category renames the bar and the tab", %{
      conn: conn
    } do
      {catalogue, parent, _child} = nested_place()

      {:ok, view, _html} = live(conn, "#{@base}/categories/#{parent.uuid}/edit")

      view
      |> form("#category-form", %{"category" => %{"name" => "Gates HT"}})
      |> render_submit(%{"save_action" => "stay"})

      bar = view |> render() |> header()
      link = heading_link("Gates HT", "#{@base}/#{catalogue.uuid}?category=#{parent.uuid}")

      assert position(bar, link) != :nomatch
      refute bar =~ "Doors HT"
      assert page_title(view) =~ "Edit Gates HT"
    end

    test "new under a parent: the chain down to the parent", %{conn: conn} do
      {catalogue, parent, _child} = nested_place()

      {:ok, _view, html} =
        live(conn, "#{@base}/#{catalogue.uuid}/categories/new?parent_uuid=#{parent.uuid}")

      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        detail_link(catalogue),
        browse_link(catalogue, parent),
        title("New category")
      ])
    end

    test "new under a parent the picker refuses: only the catalogue crumb", %{conn: conn} do
      catalogue = fixture_catalogue(%{name: "Target HT"})
      {_other, foreign_parent, _child} = nested_place()

      {:ok, _view, html} =
        live(
          conn,
          "#{@base}/#{catalogue.uuid}/categories/new?parent_uuid=#{foreign_parent.uuid}"
        )

      bar = header(html)

      # `offered_parent/3` sends another catalogue's category back to the
      # top level; the trail must say the same, not draw that chain.
      assert_in_order(bar, [section_link(), detail_link(catalogue), title("New category")])
      refute bar =~ "Doors HT"
      refute bar =~ foreign_parent.uuid
    end
  end

  describe "catalogue form" do
    test "edit: Catalogues / the catalogue's name, linking to its page", %{conn: conn} do
      catalogue = fixture_catalogue(%{name: "Edit me HT"})

      {:ok, _view, html} = live(conn, "#{@base}/#{catalogue.uuid}/edit")
      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        heading_link("Edit me HT", "#{@base}/#{catalogue.uuid}")
      ])

      # The catalogue is the title, not also a crumb before it.
      assert length(String.split(bar, detail_link(catalogue))) == 2
      assert tab_title(html) == "Edit Edit me HT"
    end

    test "edit: a stay-save that renames the catalogue renames the bar and the tab", %{
      conn: conn
    } do
      catalogue = fixture_catalogue(%{name: "Old name HT"})

      {:ok, view, _html} = live(conn, "#{@base}/#{catalogue.uuid}/edit")

      view
      |> form("#catalogue-form", %{"catalogue" => %{"name" => "New name HT"}})
      |> render_submit(%{"save_action" => "stay"})

      bar = view |> render() |> header()

      assert position(bar, heading_link("New name HT", "#{@base}/#{catalogue.uuid}")) != :nomatch
      refute bar =~ "Old name HT"
      assert page_title(view) =~ "Edit New name HT"
    end

    test "new: Catalogues / New catalogue, no crumbs", %{conn: conn} do
      {:ok, _view, html} = live(conn, "#{@base}/new")
      bar = header(html)

      assert_in_order(bar, [section_link(), title("New catalogue")])
      refute bar =~ ~s(href="#{@base}/0)
    end
  end

  describe "attribute groups" do
    test "the list is a page under the module", %{conn: conn} do
      {:ok, _view, html} = live(conn, "#{@base}/attributes")
      bar = header(html)

      assert_in_order(bar, [section_link(), title("Attributes")])
    end

    test "edit: Catalogues / Attributes / the group's name (text)", %{conn: conn} do
      {:ok, group} = Catalogue.create_attribute_group(%{name: "Idea doors HT"})

      {:ok, _view, html} = live(conn, "#{@base}/attributes/#{group.uuid}/edit")
      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        ~s(href="#{@base}/attributes"),
        heading_text("Idea doors HT")
      ])

      # The group has no page of its own: its name is text.
      refute bar =~ ~s(href="#{@base}/attributes/#{group.uuid})
      assert tab_title(html) == "Edit Idea doors HT"
    end

    test "new: Catalogues / Attributes / New attribute group, no heading", %{conn: conn} do
      {:ok, _view, html} = live(conn, "#{@base}/attributes/new")
      bar = header(html)

      assert_in_order(bar, [
        section_link(),
        ~s(href="#{@base}/attributes"),
        title("New attribute group")
      ])

      refute bar =~ "sr-only"
    end
  end

  describe "the landing page" do
    test "has no section: the module is the title", %{conn: conn} do
      {:ok, _view, html} = live(conn, @base)
      bar = header(html)

      assert position(bar, title("Catalogues")) != :nomatch
      # No section crumb: the module name appears once, as the title.
      refute bar =~ ~r{text-base-content/60[^>]*>\s*Catalogues\s*</a>}
    end
  end
end
