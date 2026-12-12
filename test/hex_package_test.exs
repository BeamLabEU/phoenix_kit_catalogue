defmodule PhoenixKitCatalogue.HexPackageTest do
  use ExUnit.Case, async: true

  test "Hex includes the runtime assets and keeps local media out even after uploads" do
    files = Mix.Project.config()[:package][:files]
    priv = Enum.filter(files, &(&1 == "priv" or String.starts_with?(&1, "priv/")))

    # Check the directory list itself so a clean checkout with no uploaded
    # files catches a recursive "priv" entry too.
    assert Enum.sort(priv) == ~w(priv/gettext priv/static/assets priv/static/pdfjs)
    assert Enum.all?(priv, &File.dir?/1)
  end
end
