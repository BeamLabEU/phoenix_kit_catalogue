defmodule PhoenixKitCatalogue.API.PresenterTest do
  use PhoenixKitCatalogue.DataCase, async: true

  alias PhoenixKitCatalogue.API.Presenter

  # Core ships bare codes (`ru`, `ja`) beside the `xx-YY` ones; the module's
  # slugs and translation stamps read both, and so must the shop API.
  test "a language bucket is any language-shaped key, a namespace is not one" do
    data = %{
      "_primary_language" => "en-US",
      "en-US" => %{"_name" => "Oak"},
      "zz" => %{"_name" => "Bare code"},
      "zz-ZZ" => %{"_name" => "Dialect"},
      "api" => %{"external_id" => "1"},
      "meta" => %{}
    }

    assert Enum.sort(Presenter.bucket_languages(data)) == ["en-US", "zz", "zz-ZZ"]
  end
end
