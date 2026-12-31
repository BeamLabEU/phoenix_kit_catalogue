defmodule PhoenixKitCatalogue.MigrationsTest do
  use ExUnit.Case, async: true

  alias PhoenixKitCatalogue.Migrations
  alias PhoenixKitCatalogue.Schemas.SupplierContact

  @tables ~w(
    phoenix_kit_cat_catalogues
    phoenix_kit_cat_categories
    phoenix_kit_cat_items
    phoenix_kit_cat_manufacturers
    phoenix_kit_cat_manufacturer_suppliers
    phoenix_kit_cat_suppliers
    phoenix_kit_cat_folders
    phoenix_kit_cat_item_catalogue_rules
    phoenix_kit_cat_pdfs
    phoenix_kit_cat_pdf_pages
    phoenix_kit_cat_pdf_page_contents
    phoenix_kit_cat_pdf_extractions
    phoenix_kit_cat_item_supplier_info
    phoenix_kit_cat_attribute_groups
    phoenix_kit_cat_attributes
    phoenix_kit_cat_attribute_values
    phoenix_kit_cat_item_attribute_groups
    phoenix_kit_cat_item_attribute_sets
    phoenix_kit_cat_item_dependencies
    phoenix_kit_cat_supplier_contacts
  )

  test "chain is V8 and marks phoenix_kit_cat_catalogues" do
    assert Migrations.current_version() == 8
    assert Migrations.version_table() == "phoenix_kit_cat_catalogues"
  end

  test "up_statements creates every owned table idempotently and stamps the marker" do
    stmts = Migrations.up_statements("public")

    for t <- @tables do
      assert Enum.any?(stmts, &String.contains?(&1, "CREATE TABLE IF NOT EXISTS public.#{t} (")),
             "missing CREATE TABLE for #{t}"
    end

    assert List.last(stmts) ==
             "COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:8'"
  end

  test "no statement can destroy data, in either direction" do
    all = Migrations.up_statements("public") ++ Migrations.down_statements("public", 0)

    for s <- all do
      # `ON DELETE CASCADE|RESTRICT|SET NULL` is core's own FK referential
      # action, copied verbatim from the dump authority — not a DROP/
      # TRUNCATE/DELETE statement. The slug projection sync function's
      # own `DELETE FROM <projection> WHERE <owner>_uuid = NEW.uuid` is
      # the one allowed DELETE (core's own `ShopSlugProjection`
      # precedent) — it only ever clears rows of the projection it is
      # about to re-insert, never a base table. `DROP TRIGGER IF
      # EXISTS ... ON <table>` drops a schema object (the trigger),
      # never data, and is the Global Constraints' own idempotent-chain
      # idiom for replacing a trigger definition. Strip all three
      # before scanning for the real destructive verbs the Global
      # Constraints forbid.
      scanned =
        s
        |> (&Regex.replace(
              ~r/ON DELETE (CASCADE|RESTRICT|SET NULL|SET DEFAULT|NO ACTION)/i,
              &1,
              ""
            )).()
        |> (&Regex.replace(
              ~r/DELETE FROM \S+phoenix_kit_cat_(item|category)_slugs WHERE \S+_uuid = NEW\.uuid;/i,
              &1,
              ""
            )).()
        |> (&Regex.replace(~r/DROP TRIGGER IF EXISTS \S+ ON \S+/i, &1, "")).()

      refute scanned =~ ~r/\b(DROP|TRUNCATE|DELETE)\b/i, "destructive statement: #{s}"
      refute scanned =~ ~r/ALTER TABLE .* DROP/i, "destructive statement: #{s}"
    end
  end

  test "every CREATE INDEX and constraint is guarded" do
    for s <- Migrations.up_statements("public"), s =~ ~r/CREATE (UNIQUE )?INDEX/ do
      assert s =~ ~r/CREATE (UNIQUE )?INDEX IF NOT EXISTS/
    end

    for s <- Migrations.up_statements("public"), s =~ ~r/ADD CONSTRAINT/ do
      assert s =~ ~r/DO \$(?:pk_guard)?\$/ and s =~ ~r/IF NOT EXISTS/
    end
  end

  # Verbatim from `psql \d <table>` on the live decor3dprint_test database
  # (18 tables, read-only cross-check — no writes) — all 40 index names
  # this chain owns. A prior version of "every CREATE INDEX ... is
  # guarded" above stayed green with all 40 deleted, because it only
  # scans statements that already exist; this pins the actual set.
  @indexes ~w(
    phoenix_kit_cat_attribute_values_attr_key_index
    phoenix_kit_cat_attribute_values_attr_position_index
    phoenix_kit_cat_attribute_values_default_index
    phoenix_kit_cat_attributes_group_key_index
    phoenix_kit_cat_attributes_group_position_index
    phoenix_kit_cat_catalogues_folder_uuid_index
    phoenix_kit_cat_catalogues_kind_smart_index
    phoenix_kit_cat_catalogues_status_index
    phoenix_kit_cat_categories_catalogue_uuid_index
    phoenix_kit_cat_categories_catalogue_uuid_position_index
    phoenix_kit_cat_categories_parent_index
    phoenix_kit_cat_categories_status_index
    phoenix_kit_cat_folders_parent_uuid_position_index
    phoenix_kit_cat_folders_status_index
    phoenix_kit_cat_item_attr_groups_group_index
    phoenix_kit_cat_item_attr_groups_item_index
    phoenix_kit_cat_item_attribute_sets_set_uuid_index
    phoenix_kit_cat_item_catalogue_rules_item_index
    phoenix_kit_cat_item_catalogue_rules_pair_index
    phoenix_kit_cat_item_catalogue_rules_referenced_index
    phoenix_kit_cat_item_supplier_info_current_pair_uniq
    phoenix_kit_cat_item_supplier_info_item_index
    phoenix_kit_cat_item_supplier_info_primary_uniq
    phoenix_kit_cat_item_supplier_info_supplier_index
    phoenix_kit_cat_items_catalogue_uuid_index
    phoenix_kit_cat_items_catalogue_uuid_status_index
    phoenix_kit_cat_items_category_uuid_index
    phoenix_kit_cat_items_manufacturer_uuid_index
    phoenix_kit_cat_items_primary_supplier_uuid_index
    phoenix_kit_cat_items_status_index
    phoenix_kit_cat_manufacturer_suppliers_manufacturer_uuid_suppli
    phoenix_kit_cat_manufacturers_crm_company_uuid_index
    phoenix_kit_cat_manufacturers_status_index
    phoenix_kit_cat_pdf_extractions_extraction_status_index
    phoenix_kit_cat_pdf_page_contents_text_trgm_index
    phoenix_kit_cat_pdf_pages_content_hash_index
    phoenix_kit_cat_pdfs_file_uuid_index
    phoenix_kit_cat_pdfs_status_index
    phoenix_kit_cat_suppliers_crm_company_uuid_index
    phoenix_kit_cat_suppliers_status_index
    phoenix_kit_cat_item_slugs_item_uuid_idx
    phoenix_kit_cat_category_slugs_category_uuid_idx
    phoenix_kit_cat_item_attribute_sets_selected_values_gin
    phoenix_kit_cat_items_external_id_uniq
    phoenix_kit_cat_categories_external_id_uniq
    phoenix_kit_cat_item_dependencies_item_uuid_position_index
    phoenix_kit_cat_item_dependencies_target_catalogue_uuid_index
    phoenix_kit_cat_item_dependencies_target_category_uuid_index
    phoenix_kit_cat_item_dependencies_target_item_uuid_index
    phoenix_kit_cat_items_catalogue_thickness_index
    phoenix_kit_cat_supplier_contacts_supplier_uuid_position_index
    phoenix_kit_cat_supplier_contacts_primary_per_kind_index
  )

  # Same source, all 50 constraint names (18 PKs + 19 FKs + 13 CHECKs),
  # plus V4's two item-type CHECKs.
  @constraints ~w(
    phoenix_kit_cat_catalogues_pkey
    phoenix_kit_cat_folders_pkey
    phoenix_kit_cat_categories_pkey
    phoenix_kit_cat_manufacturers_pkey
    phoenix_kit_cat_suppliers_pkey
    phoenix_kit_cat_manufacturer_suppliers_pkey
    phoenix_kit_cat_items_pkey
    phoenix_kit_cat_item_catalogue_rules_pkey
    phoenix_kit_cat_item_supplier_info_pkey
    phoenix_kit_cat_pdf_page_contents_pkey
    phoenix_kit_cat_pdfs_pkey
    phoenix_kit_cat_pdf_pages_pkey
    phoenix_kit_cat_pdf_extractions_pkey
    phoenix_kit_cat_attribute_groups_pkey
    phoenix_kit_cat_attributes_pkey
    phoenix_kit_cat_attribute_values_pkey
    phoenix_kit_cat_item_attribute_groups_pkey
    phoenix_kit_cat_item_attribute_sets_pkey
    phoenix_kit_cat_attribute_values_attribute_uuid_fkey
    phoenix_kit_cat_attributes_group_uuid_fkey
    phoenix_kit_cat_catalogues_folder_uuid_fkey
    phoenix_kit_cat_categories_catalogue_uuid_fkey
    phoenix_kit_cat_categories_parent_uuid_fkey
    phoenix_kit_cat_folders_parent_uuid_fkey
    phoenix_kit_cat_item_attribute_groups_attribute_group_uuid_fkey
    phoenix_kit_cat_item_attribute_groups_item_uuid_fkey
    phoenix_kit_cat_item_attribute_sets_item_uuid_fkey
    phoenix_kit_cat_item_catalogue_r_referenced_catalogue_uuid_fkey
    phoenix_kit_cat_item_catalogue_rules_item_uuid_fkey
    phoenix_kit_cat_item_supplier_info_item_uuid_fkey
    phoenix_kit_cat_items_catalogue_uuid_fkey
    phoenix_kit_cat_items_category_uuid_fkey
    phoenix_kit_cat_items_primary_supplier_uuid_fkey
    phoenix_kit_cat_pdf_extractions_file_uuid_fkey
    phoenix_kit_cat_pdf_pages_content_hash_fkey
    phoenix_kit_cat_pdf_pages_file_uuid_fkey
    phoenix_kit_cat_pdfs_file_uuid_fkey
    phoenix_kit_cat_catalogues_discount_pct_check
    phoenix_kit_cat_catalogues_kind_check
    phoenix_kit_cat_manufacturer_suppliers_mfr_source_check
    phoenix_kit_cat_manufacturer_suppliers_sup_source_check
    phoenix_kit_cat_items_default_value_check
    phoenix_kit_cat_items_discount_pct_check
    phoenix_kit_cat_items_manufacturer_source_check
    phoenix_kit_cat_item_catalogue_rules_value_check
    phoenix_kit_cat_item_supplier_info_supplier_source_check
    phoenix_kit_cat_attribute_groups_status_check
    phoenix_kit_cat_attributes_kind_check
    phoenix_kit_cat_attributes_status_check
    phoenix_kit_cat_attribute_values_status_check
    phoenix_kit_cat_catalogues_item_type_check
    phoenix_kit_cat_items_item_type_check
    phoenix_kit_cat_catalogues_ai_notes_length_check
    phoenix_kit_cat_categories_ai_notes_length_check
    phoenix_kit_cat_items_ai_notes_length_check
    phoenix_kit_cat_item_dependencies_pkey
    phoenix_kit_cat_item_dependencies_one_target_check
    phoenix_kit_cat_item_dependencies_not_self_check
    phoenix_kit_cat_item_dependencies_quantity_check
    phoenix_kit_cat_item_dependencies_item_uuid_fkey
    phoenix_kit_cat_item_dependencies_target_catalogue_uuid_fkey
    phoenix_kit_cat_item_dependencies_target_category_uuid_fkey
    phoenix_kit_cat_item_dependencies_target_item_uuid_fkey
    phoenix_kit_cat_items_length_mm_check
    phoenix_kit_cat_items_width_mm_check
    phoenix_kit_cat_items_thickness_mm_check
    phoenix_kit_cat_items_pack_size_check
    phoenix_kit_cat_item_supplier_info_pack_size_check
    phoenix_kit_cat_supplier_contacts_pkey
    phoenix_kit_cat_supplier_contacts_kind_check
    phoenix_kit_cat_supplier_contacts_supplier_uuid_fkey
  )

  test "every pinned index name appears inside a CREATE ... IF NOT EXISTS statement" do
    stmts = Migrations.up_statements("public")

    for name <- @indexes do
      assert Enum.any?(stmts, &(&1 =~ ~r/CREATE (UNIQUE )?INDEX IF NOT EXISTS #{name}\b/)),
             "missing guarded index #{name}"
    end

    assert length(@indexes) ==
             Enum.count(stmts, &(&1 =~ ~r/CREATE (UNIQUE )?INDEX IF NOT EXISTS/))
  end

  test "every pinned constraint name appears inside a guarded DO $$ block" do
    stmts = Migrations.up_statements("public")

    for name <- @constraints do
      assert Enum.any?(stmts, fn s ->
               s =~ ~r/DO \$(?:pk_guard)?\$/ and s =~ ~r/ADD CONSTRAINT #{name}\b/
             end),
             "missing guarded constraint #{name}"
    end

    # Every constraint guard is pinned (V3's data copy is a DO block too,
    # but not a guard).
    assert length(@constraints) ==
             Enum.count(stmts, &(&1 =~ ~r/DO \$(?:pk_guard)?\$/ and &1 =~ "ADD CONSTRAINT"))
  end

  test "down only rewrites the marker" do
    assert Migrations.down_statements("public", 0) ==
             ["COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS NULL"]

    assert Migrations.down_statements("public", 1) ==
             ["COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:1'"]
  end

  @v2_tables ~w(phoenix_kit_cat_item_slugs phoenix_kit_cat_category_slugs)
  @v2_functions ~w(sync_cat_item_slugs sync_cat_category_slugs)
  @v2_triggers ~w(trg_cat_item_slugs trg_cat_category_slugs)

  test "V2 adds the slug column, the projections and the GIN index" do
    joined = Enum.join(Migrations.up_statements("public"), "\n")

    for t <- ~w(phoenix_kit_cat_items phoenix_kit_cat_categories) do
      assert joined =~
               "ALTER TABLE public.#{t} ADD COLUMN IF NOT EXISTS slug jsonb DEFAULT '{}'::jsonb NOT NULL"
    end

    for t <- @v2_tables, do: assert(joined =~ "CREATE TABLE IF NOT EXISTS public.#{t} (")

    for f <- @v2_functions,
        do: assert(joined =~ "CREATE OR REPLACE FUNCTION public.#{f}() RETURNS trigger")

    for tr <- @v2_triggers, do: assert(joined =~ "CREATE TRIGGER #{tr}\n")

    assert joined =~
             "CREATE INDEX IF NOT EXISTS phoenix_kit_cat_item_attribute_sets_selected_values_gin ON public.phoenix_kit_cat_item_attribute_sets USING gin ((data -> 'selected_value_slugs'))"

    assert List.last(Migrations.up_statements("public")) ==
             "COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:8'"
  end

  test "V4 adds the item-type columns and their guarded CHECKs" do
    stmts = Migrations.up_statements("public")

    assert "ALTER TABLE public.phoenix_kit_cat_catalogues ADD COLUMN IF NOT EXISTS item_type character varying(20) DEFAULT 'goods'::character varying NOT NULL" in stmts

    assert "ALTER TABLE public.phoenix_kit_cat_items ADD COLUMN IF NOT EXISTS item_type character varying(20)" in stmts

    catalogue_check = Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_catalogues_item_type_check"))
    assert catalogue_check =~ ~r/DO \$(?:pk_guard)?\$/
    assert catalogue_check =~ "'goods'::character varying, 'service'::character varying"
    refute catalogue_check =~ "IS NULL"

    item_check = Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_items_item_type_check"))
    assert item_check =~ ~r/DO \$(?:pk_guard)?\$/
    assert item_check =~ "(item_type IS NULL) OR"
    assert item_check =~ "'goods'::character varying, 'service'::character varying"
  end

  test "V4 leaves the V1 CREATE TABLE DDL alone" do
    for t <- ~w(phoenix_kit_cat_catalogues phoenix_kit_cat_items) do
      create =
        Enum.find(
          Migrations.up_statements("public"),
          &(&1 =~ "CREATE TABLE IF NOT EXISTS public.#{t} (")
        )

      refute create =~ "item_type"
    end
  end

  test "up_statements(prefix, 3) stops before V4" do
    joined = Enum.join(Migrations.up_statements("public", 3), "\n")
    refute joined =~ "item_type"
    assert joined =~ "pkc_schema:3"
  end

  test "V6 adds the internal flag, the AI notes and the dependencies table" do
    stmts = Migrations.up_statements("public")

    assert "ALTER TABLE public.phoenix_kit_cat_categories ADD COLUMN IF NOT EXISTS internal boolean DEFAULT false NOT NULL" in stmts

    for t <- ~w(phoenix_kit_cat_catalogues phoenix_kit_cat_categories phoenix_kit_cat_items) do
      assert "ALTER TABLE public.#{t} ADD COLUMN IF NOT EXISTS ai_notes text" in stmts
      check = Enum.find(stmts, &(&1 =~ "#{t}_ai_notes_length_check"))
      assert check =~ ~r/DO \$(?:pk_guard)?\$/
      assert check =~ "char_length(ai_notes) <= 10000"
    end

    one_target = Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_item_dependencies_one_target_check"))

    assert one_target =~
             "num_nonnulls(target_catalogue_uuid, target_category_uuid, target_item_uuid) = 1"

    for column <- ~w(item_uuid target_catalogue_uuid target_category_uuid target_item_uuid) do
      fk = Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_item_dependencies_#{column}_fkey"))
      assert fk =~ "FOREIGN KEY (#{column})"
      assert fk =~ "ON DELETE CASCADE"
    end
  end

  test "V7 adds the dimensions, the generated area and volume, pack sizes and the cost unit" do
    stmts = Migrations.up_statements("public")
    joined = Enum.join(stmts, "\n")

    for column <- ~w(length_mm width_mm thickness_mm) do
      assert "ALTER TABLE public.phoenix_kit_cat_items ADD COLUMN IF NOT EXISTS #{column} numeric(10,3)" in stmts

      assert joined =~
               "ADD CONSTRAINT phoenix_kit_cat_items_#{column}_check CHECK (((#{column} IS NULL) OR (#{column} > (0)::numeric)))"
    end

    # A product with a constant, never a division: numeric keeps every digit.
    assert "ALTER TABLE public.phoenix_kit_cat_items ADD COLUMN IF NOT EXISTS area_m2 numeric GENERATED ALWAYS AS (((length_mm * width_mm) * 0.000001)) STORED" in stmts

    assert "ALTER TABLE public.phoenix_kit_cat_items ADD COLUMN IF NOT EXISTS volume_m3 numeric GENERATED ALWAYS AS ((((length_mm * width_mm) * thickness_mm) * 0.000000001)) STORED" in stmts

    for table <- ~w(phoenix_kit_cat_items phoenix_kit_cat_item_supplier_info) do
      assert "ALTER TABLE public.#{table} ADD COLUMN IF NOT EXISTS pack_size numeric(14,4)" in stmts
      assert joined =~ "ADD CONSTRAINT #{table}_pack_size_check CHECK"
    end

    assert "ALTER TABLE public.phoenix_kit_cat_item_supplier_info ADD COLUMN IF NOT EXISTS cost_unit character varying(20)" in stmts

    assert "CREATE INDEX IF NOT EXISTS phoenix_kit_cat_items_catalogue_thickness_index ON public.phoenix_kit_cat_items USING btree (catalogue_uuid, thickness_mm)" in stmts

    # The dimensions are stored as given: no rule relates one to another.
    refute joined =~ ~r/length_mm\s*[<>]=?\s*width_mm/
  end

  test "V8 adds the supplier contacts table, one primary per kind, cascading with the supplier" do
    stmts = Migrations.up_statements("public")

    primary =
      Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_supplier_contacts_primary_per_kind_index"))

    assert primary =~ "CREATE UNIQUE INDEX IF NOT EXISTS"
    assert primary =~ "(supplier_uuid, kind) WHERE is_primary"

    fk = Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_supplier_contacts_supplier_uuid_fkey"))
    assert fk =~ "REFERENCES public.phoenix_kit_cat_suppliers(uuid) ON DELETE CASCADE"

    kinds = Enum.find(stmts, &(&1 =~ "phoenix_kit_cat_supplier_contacts_kind_check"))

    for kind <- SupplierContact.kinds() do
      assert kinds =~ "'#{kind}'::character varying"
    end

    backfill = Enum.find(stmts, &(&1 =~ "INSERT INTO public.phoenix_kit_cat_supplier_contacts"))
    assert backfill =~ "NOT EXISTS"
  end

  test "up_statements(prefix, 6) stops before V7" do
    joined = Enum.join(Migrations.up_statements("public", 6), "\n")

    refute joined =~ "length_mm"
    refute joined =~ "cost_unit"
    assert joined =~ "phoenix_kit_cat_item_dependencies"
    refute joined =~ "phoenix_kit_cat_supplier_contacts"
    assert joined =~ "pkc_schema:6"
  end

  test "up_statements(prefix, 7) stops before V8" do
    joined = Enum.join(Migrations.up_statements("public", 7), "\n")

    assert joined =~ "length_mm"
    refute joined =~ "phoenix_kit_cat_supplier_contacts"
    assert joined =~ "pkc_schema:7"
  end

  test "up_statements(prefix, 5) stops before V6" do
    joined = Enum.join(Migrations.up_statements("public", 5), "\n")
    refute joined =~ "ai_notes"
    refute joined =~ "phoenix_kit_cat_item_dependencies"
    refute joined =~ "internal boolean"
    assert joined =~ "pkc_schema:5"
  end

  test "down from V4 to V3 only re-stamps the marker" do
    assert Migrations.down_statements("public", 3) == [
             "COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:3'"
           ]
  end

  test "V5 adds the external_id unique indexes, partial and per catalogue" do
    stmts = Migrations.up_statements("public")

    for {table, index} <- [
          {"phoenix_kit_cat_items", "phoenix_kit_cat_items_external_id_uniq"},
          {"phoenix_kit_cat_categories", "phoenix_kit_cat_categories_external_id_uniq"}
        ] do
      statement = Enum.find(stmts, &(&1 =~ "CREATE UNIQUE INDEX IF NOT EXISTS #{index} ON "))
      assert statement, "missing #{index}"
      assert statement =~ "public.#{table} USING btree (catalogue_uuid, "
      assert statement =~ "'external_id'"
      assert statement =~ "'deleted'"
      assert statement =~ "IS NOT NULL"
    end
  end

  test "up_statements(prefix, 4) stops before V5" do
    joined = Enum.join(Migrations.up_statements("public", 4), "\n")
    refute joined =~ "external_id"
    assert joined =~ "pkc_schema:4"
  end

  test "down from V5 to V4 only re-stamps the marker" do
    assert Migrations.down_statements("public", 4) == [
             "COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:4'"
           ]
  end

  test "down to 1 only re-stamps the marker" do
    assert Migrations.down_statements("public", 1) == [
             "COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:1'"
           ]
  end

  test "prefix is validated before it reaches DDL" do
    assert_raise ArgumentError, fn -> Migrations.up_statements("public; DROP") end
  end

  test "up_statements(prefix, 1) emits only V1 and stamps pkc_schema:1" do
    stmts = Migrations.up_statements("public", 1)
    joined = Enum.join(stmts, "\n")

    for t <- @v2_tables, do: refute(joined =~ t)
    for f <- @v2_functions, do: refute(joined =~ f)
    for tr <- @v2_triggers, do: refute(joined =~ tr)
    refute joined =~ "ADD COLUMN IF NOT EXISTS slug"
    refute joined =~ "phoenix_kit_cat_item_attribute_sets_selected_values_gin"
    refute joined =~ "item_type"

    assert List.last(stmts) ==
             "COMMENT ON TABLE public.phoenix_kit_cat_catalogues IS 'pkc_schema:1'"
  end

  test "up_statements/2 defaults target to current_version/0" do
    assert Migrations.up_statements("public") == Migrations.up_statements("public", 8)
  end

  test "the module registers the chain" do
    assert PhoenixKitCatalogue.migration_module() == Migrations
  end

  test "parents are created before children (FK targets exist first)" do
    stmts = Migrations.up_statements("public")

    idx = fn t ->
      Enum.find_index(stmts, &String.contains?(&1, "CREATE TABLE IF NOT EXISTS public.#{t} ("))
    end

    assert idx.("phoenix_kit_cat_catalogues") < idx.("phoenix_kit_cat_categories")
    assert idx.("phoenix_kit_cat_categories") < idx.("phoenix_kit_cat_items")
    assert idx.("phoenix_kit_cat_manufacturers") < idx.("phoenix_kit_cat_items")
    assert idx.("phoenix_kit_cat_suppliers") < idx.("phoenix_kit_cat_item_supplier_info")
    assert idx.("phoenix_kit_cat_pdf_page_contents") < idx.("phoenix_kit_cat_pdf_pages")
    assert idx.("phoenix_kit_cat_items") < idx.("phoenix_kit_cat_item_attribute_sets")
  end
end
