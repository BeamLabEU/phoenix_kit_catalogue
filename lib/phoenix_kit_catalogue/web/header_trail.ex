defmodule PhoenixKitCatalogue.Web.HeaderTrail do
  @moduledoc """
  What a page under a catalogue hands core's admin header.

  Core draws `Project · Admin Panel / page_section / crumbs… / title`; a
  page only says where it is. Under this module the section is always
  `Catalogues` (the admin tab, linking to the landing page) and the crumbs
  are every level above the page: the catalogue, then each category down to
  the one the page is in. A form must show the trail of the level page it
  was opened from; a trail that loses a level is the header's one rule
  broken.

  A new-record page is titled by what it makes (`New item`). An edit page is
  titled by its record (`assign_edit/4`): the bar ends in the record's name,
  with no "Edit" word and no record crumb before it, and the browser tab
  reads "Edit <name>", which is how an open editor is told from the page it
  edits. The name links to the record's own page when it has one (a
  catalogue's or a category's level page); an item and an attribute group
  have none. That is core's `page_heading`, which the bar knows from 3.12.0,
  this module's floor.

  `LevelSwitchers` builds the detail page's crumbs from what it has already
  loaded; this module reads the chain from the database for the pages that
  load nothing else about it.
  """

  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Paths
  alias PhoenixKitCatalogue.Schemas.Category

  @doc """
  The crumbs from the catalogue down to `category` — the catalogue, its
  ancestors, then the category itself — each linking to its level page,
  named in `locale`. `[]` without a catalogue; the catalogue alone for a
  `nil` category, one that no longer exists, or one of another catalogue.
  """
  @spec place_crumbs(map() | nil, Category.t() | String.t() | nil, String.t() | nil) :: [map()]
  def place_crumbs(nil, _category, _locale), do: []

  def place_crumbs(catalogue, category, locale) do
    catalogue = Catalogue.localize_one(catalogue, locale)

    [
      %{label: catalogue.name, path: Paths.catalogue_detail(catalogue.uuid)}
      | category_crumbs(catalogue.uuid, category, locale)
    ]
  end

  @doc """
  Keeps the part of a root-to-leaf trail reachable in the active tree.
  A restored branch starts at the catalogue while its parent is trashed.
  """
  @spec active_branch([Category.t()]) :: [Category.t()]
  def active_branch(trail) do
    trail
    |> Enum.reverse()
    |> Enum.take_while(&(&1.status == "active"))
    |> Enum.reverse()
  end

  @doc """
  Assigns the header of the edit page of the record called `name`:
  `page_title` ("Edit <name>", the browser tab), `page_heading` (the name,
  what the bar shows), `page_heading_path` (`path`, the record's own page,
  `nil` when it has none) and `page_crumbs` (`crumbs`, the levels above the
  record).

  A blank or `nil` name becomes "Untitled" in both titles, so the tab never
  reads "Edit " with nothing after it.

  Core's admin `on_mount` clears `page_heading` on every `handle_params/3`
  after the first. The form pages have no patch, so they call this where the
  record is loaded (`mount/3`) and again after a save, which may have
  renamed or moved it; a page that patches calls it in `handle_params/3`.

  The strings are this module's own: its catalogues cover languages core's
  do not, so core's `PhoenixKitWeb.PageHeading.assign_edit/3` is not called.
  """
  @spec assign_edit(Phoenix.LiveView.Socket.t(), String.t() | nil, [map()], String.t() | nil) ::
          Phoenix.LiveView.Socket.t()
  def assign_edit(socket, name, crumbs, path \\ nil) do
    name = display_name(name)

    Phoenix.Component.assign(socket,
      page_title: Gettext.gettext(PhoenixKitCatalogue.Gettext, "Edit %{name}", name: name),
      page_heading: name,
      page_heading_path: path,
      page_crumbs: crumbs
    )
  end

  @doc """
  The name as the header shows it: trimmed, and "Untitled" when nothing is
  left.
  """
  @spec display_name(String.t() | nil) :: String.t()
  def display_name(name) when is_binary(name) do
    case String.trim(name) do
      "" -> Gettext.gettext(PhoenixKitCatalogue.Gettext, "Untitled")
      trimmed -> trimmed
    end
  end

  def display_name(_name), do: Gettext.gettext(PhoenixKitCatalogue.Gettext, "Untitled")

  defp category_crumbs(_catalogue_uuid, nil, _locale), do: []

  defp category_crumbs(catalogue_uuid, uuid, locale) when is_binary(uuid) do
    case Catalogue.get_category(uuid) do
      nil -> []
      category -> category_crumbs(catalogue_uuid, category, locale)
    end
  end

  defp category_crumbs(
         catalogue_uuid,
         %Category{catalogue_uuid: catalogue_uuid} = category,
         locale
       ) do
    category.uuid
    |> Catalogue.list_category_ancestors()
    |> Kernel.++([category])
    |> active_branch()
    |> Catalogue.localize(locale)
    |> Enum.map(&%{label: &1.name, path: Paths.category_browse(catalogue_uuid, &1.uuid)})
  end

  defp category_crumbs(_catalogue_uuid, %Category{}, _locale), do: []
end
