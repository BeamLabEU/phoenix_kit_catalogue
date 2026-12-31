defmodule PhoenixKitCatalogue.CorePinConformanceTest do
  use ExUnit.Case, async: true

  @moduledoc """
  Guards the `:phoenix_kit` requirement against being re-narrowed to a single
  core MINOR (the three-segment trap), and against a local path override
  reaching a commit.

  The trap is the three-segment form: `~> 3.15.x` expands to
  `>= 3.15.x and < 3.16.0`, so no 3.16 or later core satisfies it. The breakage
  lands on CONSUMERS, never here — a host depending on both this module and a
  newer core minor gets an unsolvable dependency set and `mix deps.get` fails
  outright, with no degraded mode. Nothing else in this repo's own test run
  would notice, which is why the check is a test rather than a convention.

  The requirement is `>= 3.15.0 and < 4.0.0`. The floor is the
  first core with `PhoenixKit.Migrations.ModuleChain` (this module reads its
  migration version through it) and with `<.drag_handle>` and
  `<.load_more has_more>` (its pages render them): on an older core the
  module does not compile. It also carries 3.13.0, the first core
  whose orphan-file check honours a module's `file_references/0` for a
  table outside `public`, so a host with a schema prefix no longer has the
  PDF library's files and the catalogue's images trashed as orphans. It
  also carries 3.12.0's admin header `page_heading`: an edit page shows the
  record's name in the bar and "Edit <name>" in the browser tab, and this
  module's edit pages no longer carry a record crumb, so on an older core
  they would lose the link back to the record's level. And everything else
  this module builds on: Content-Security-Policy support (`PhoenixKitWeb.CSP`,
  a CSP-clean `<.input>` and `<.preview_card>`, since 3.10.0), the machine
  API (`PhoenixKit.API.Tool`, the optional `api_tools/0` callback,
  `Activity.log_many/2`), the shared toolkits (`Activity.log/3`,
  `PhoenixKitWeb.Actor`, `TreePicker`, `ResourceFolders`,
  `PhoenixKitWeb.Attachments`, `Users.ViewPrefs`) and the `file_references/0`
  and `expected_schema/0` callbacks. The ceiling is open through every core
  3.x.
  """

  @must_admit ["3.15.0", "3.15.1", "3.16.0", "3.99.9"]
  @must_reject [
    "1.7.236",
    "2.0.0",
    "2.65.0",
    "2.99.4",
    "3.0.0",
    "3.5.0",
    "3.10.0",
    "3.11.0",
    "3.11.9",
    "3.12.0",
    "3.12.9",
    "3.13.0",
    "3.13.9",
    "3.14.0",
    "3.14.1",
    "3.14.9",
    "4.0.0"
  ]

  test "the :phoenix_kit requirement admits every core >= 3.15.0 minor and nothing else" do
    requirement = core_requirement()

    assert match?({:ok, _parsed}, Version.parse_requirement(requirement)),
           "`:phoenix_kit` requirement #{inspect(requirement)} is not a valid requirement"

    for version <- @must_admit do
      assert Version.match?(version, requirement),
             "`:phoenix_kit` requirement #{inspect(requirement)} rejects core #{version}. " <>
               "A pin that excludes a core minor breaks `mix deps.get` for every host " <>
               "running this module alongside that core. Keep the floor patch-precise " <>
               "and the ceiling open (`>= 3.15.0 and < 4.0.0`), never a three-segment `~>`."
    end

    for version <- @must_reject do
      refute Version.match?(version, requirement),
             "`:phoenix_kit` requirement #{inspect(requirement)} admits core #{version}, " <>
               "which is outside the range this module is verified against."
    end
  end

  # Resolution order matters. `Mix.Project.config()` is exact, but it reports the
  # dep as it resolved THIS run — and `pk_dep/3` rewrites it to a `path:` tuple
  # whenever PHOENIX_KIT_PATH is exported, which is the workspace's sanctioned way
  # to run this suite against unreleased core. Reading the committed literal from
  # mix.exs as a fallback keeps the check meaningful under that override instead
  # of failing the documented workflow — and it still fails when a path dep is
  # COMMITTED, because then there is no literal left to find.
  defp core_requirement do
    resolved_requirement() || committed_requirement() ||
      flunk("""
      No version requirement found for `:phoenix_kit`.

      Neither the resolved dep nor mix.exs carries one, which means a `path:`
      dep has been committed. That ships a broken package and breaks every
      other consumer's build — restore the published requirement.
      """)
  end

  defp resolved_requirement do
    Mix.Project.config()
    |> Keyword.get(:deps, [])
    |> Enum.find_value(fn
      {:phoenix_kit, requirement} when is_binary(requirement) -> requirement
      {:phoenix_kit, requirement, _opts} when is_binary(requirement) -> requirement
      _ -> nil
    end)
  end

  # First match wins, matching how every other tool in the workspace reads this
  # pin. Covers both the bare `{:phoenix_kit, "..."}` and the `pk_dep(:phoenix_kit,
  # "...")` forms, since the captured text is identical in each.
  defp committed_requirement do
    case Regex.run(~r/:phoenix_kit,\s*"([^"]+)"/, File.read!("mix.exs")) do
      [_full, requirement] -> requirement
      _ -> nil
    end
  end
end
