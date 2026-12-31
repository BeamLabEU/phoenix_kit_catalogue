# Check if the test database exists
db_name =
  Application.get_env(:phoenix_kit_catalogue, PhoenixKitCatalogue.Test.Repo)[:database] ||
    "phoenix_kit_catalogue_test"

# S014: refuse before anything else touches the database — see
# PhoenixKitCatalogue.Test.LiveDatabaseGuard's moduledoc for why this
# exists alongside (not instead of) the external `pk-test` wrapper.
PhoenixKitCatalogue.Test.LiveDatabaseGuard.check!(db_name)

# One classified connection attempt, with the repo's OWN credentials and
# transport, before anything starts the pool.
#
# This replaces a `psql -lqt` listing. That check asked the wrong question:
# it ran as the shell's user over a unix socket, so it reported "the
# database is there" and said nothing about whether the CONFIGURED role
# could reach it over TCP. When it could not, the answer arrived minutes
# later as a pool checkout timeout that reads like a flaky test.
db_check =
  case PhoenixKit.TestSupport.PostgresPreflight.check(
         Application.get_env(:phoenix_kit_catalogue, PhoenixKitCatalogue.Test.Repo, [])
       ) do
    :ok ->
      :exists

    {:error, _reason, message} ->
      IO.puts(:stderr, "\n" <> message)
      :not_found
  end

repo_available =
  if db_check == :not_found do
    IO.puts("""
    \n⚠  Cannot reach test database "#{db_name}" — integration tests will be excluded.
       The reason is printed above.
    """)

    false
  else
    try do
      {:ok, _} = PhoenixKitCatalogue.Test.Repo.start_link()

      # Apply newly shipped core migrations on each boot. Running an
      # Ecto migration at a fixed version would cache it after the first run.
      PhoenixKit.Migration.ensure_current(PhoenixKitCatalogue.Test.Repo, log: false)

      # The tables other modules own (core 3.0 no longer creates them): their real
      # chains, in dependency order.
      for chain <- [PhoenixKitAI.Migrations, PhoenixKitComments.Migrations],
          stmt <- chain.up_statements("public") do
        PhoenixKitCatalogue.Test.Repo.query!(stmt)
      end

      # Attribute sets use the entities module's managed blueprints.
      for stmt <- PhoenixKitEntities.Migrations.up_statements("public") do
        PhoenixKitCatalogue.Test.Repo.query!(stmt)
      end

      # Replay the idempotent module chain when behind. Its up/1 uses
      # execute/1, which requires an Ecto migration runner.
      if PhoenixKitCatalogue.Migrations.migrated_version_runtime(prefix: "public") <
           PhoenixKitCatalogue.Migrations.current_version() do
        for stmt <- PhoenixKitCatalogue.Migrations.up_statements("public") do
          PhoenixKitCatalogue.Test.Repo.query!(stmt)
        end
      end

      # Core leaves the locale segment out of an admin path on a
      # single-language site and on a multilingual one that serves its
      # primary language prefixless; this suite's routes and expectations
      # are the prefixed `/en/admin/...` shape, so the test site is a
      # multilingual one with the prefix kept.
      {:ok, _} = PhoenixKit.Modules.Languages.enable_system()
      {:ok, _} = PhoenixKit.Modules.Languages.set_default_language_no_prefix(false)

      Ecto.Adapters.SQL.Sandbox.mode(PhoenixKitCatalogue.Test.Repo, :manual)
      true
    rescue
      # Catch only DB-connectivity failure modes — anything else (in
      # particular `UndefinedFunctionError`, which surfaces when the
      # pinned `phoenix_kit` is older than the migration helper this
      # file calls) propagates so version mismatches and code bugs
      # don't masquerade as "DB unavailable" with the full
      # `:integration` suite silently excluded.
      e in [DBConnection.ConnectionError, Postgrex.Error] ->
        IO.puts("""
        \n⚠  Could not connect to test database — integration tests will be excluded.
           The reason is printed above.
           Error: #{Exception.message(e)}
        """)

        false
    catch
      :exit, reason ->
        IO.puts("""
        \n⚠  Could not connect to test database — integration tests will be excluded.
           The reason is printed above.
           Error: #{inspect(reason)}
        """)

        false
    end
  end

Application.put_env(:phoenix_kit_catalogue, :test_repo_available, repo_available)

# Exclude integration tests when DB is not available.
exclude = if repo_available, do: [], else: [:integration]

# Tests for behaviour that exists in local core but not in the released pin.
# They fail against Hex because the feature isn't there yet, so the default
# run skips them:
#
#     PHOENIX_KIT_PATH=../phoenix_kit mix test --include needs_unreleased_core
#
# Currently: PhoenixKit.Migrations.ModuleChain (the shared migration-version
# reader). Delete each from the tests and this line once the pin catches up.
exclude = exclude ++ [:needs_unreleased_core]

# Force PhoenixKit's URL prefix cache to an empty string for tests so
# `Paths.index()` etc. produce paths the test router can match. Admin
# paths always get the default locale ("en") prefix, so our router
# scope is `/en/admin/catalogues`.
:persistent_term.put({PhoenixKit.Config, :url_prefix}, "/")

# Start the test Endpoint so Phoenix.LiveViewTest can drive our
# LiveViews via `live/2` with real URLs. Runs with `server: false`, so
# no port is opened.
{:ok, _} = PhoenixKitCatalogue.Test.Endpoint.start_link()

# Start a Phoenix.PubSub registered as `PhoenixKit.PubSub` so the
# catalogue's `Catalogue.PubSub.broadcast/3` calls (fired on every
# mutation) don't crash with "unknown registry". The host app provides
# this in production.
# The entities module's write path broadcasts through
# PhoenixKit.PubSub.Manager (:phoenix_kit_internal_pubsub) — the
# attribute-sets tests drive that path, so start it like entities'
# own suite does.
case PhoenixKit.PubSub.Manager.start_link([]) do
  {:ok, _} -> :ok
  {:error, {:already_started, _}} -> :ok
end

case Phoenix.PubSub.Supervisor.start_link(name: PhoenixKit.PubSub) do
  {:ok, _} -> :ok
  {:error, {:already_started, _}} -> :ok
end

# Core's API (keys, rate limits) and `Auth.register_user/2` count hits in the
# Hammer ETS table this backend owns; without it the table is absent and the
# executor tests die at `:ets.update_counter/4`.
case PhoenixKit.Users.RateLimiter.Backend.start_link([]) do
  {:ok, _} -> :ok
  {:error, {:already_started, _}} -> :ok
end

# Start a Task.Supervisor registered as `PhoenixKit.TaskSupervisor` so
# ImportLive's supervised import task can start in tests. The host app
# provides this in production.
case Task.Supervisor.start_link(name: PhoenixKit.TaskSupervisor) do
  {:ok, _} -> :ok
  {:error, {:already_started, _}} -> :ok
end

ExUnit.start(exclude: exclude)
