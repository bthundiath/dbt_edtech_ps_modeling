# Build notes — deviations from the source doc, and gotchas

This project was built from an illustrative markdown walkthrough, not a runnable repo. These are
the gaps that had to be filled to make it actually build end to end, plus the environment quirks
worth knowing before you rediscover them. Split out of the README, which had grown into a
600-line front page.

## Deviations from the doc (and why)


The markdown doc is illustrative, not a complete buildable project — a few gaps had to be
filled in to make it actually run end to end:

- **`stg_subscriptions.sql`** — listed in the doc's folder tree but its SQL was never shown.
  Written to match the staging convention (rename/cast only, no joins).
- **`int_subscriptions_with_account.sql`** — not in the doc at all, but `fct_account_health_daily`
  reads from `ref('fct_subscription_snapshot')`, which the doc also never defines. Added this
  intermediate model (mirrors `int_learning_events_with_account`: resolve `account_sk` via the
  effective-date range, once) plus **`fct_subscription_snapshot.sql`** in marts to supply it.
- **Raw `subscriptions` seed is a daily snapshot**, not the sparse periodic one I first tried.
  At the time, `fct_account_health_daily` full-outer-joined usage and subscription on exact
  `date_day` equality, so a sparse (e.g. quarterly) cadence left most usage-only days with a null
  `seats_licensed` and broke the mart's `not_null` test. Generated one row per account per calendar
  day instead (`seats_activated` ramps linearly toward the licensed count) — see the (deleted,
  one-off) generation script; the seed CSV itself is the artifact that matters.

  *Superseded in part:* that full outer join is gone. `fct_account_health_daily` now builds off
  `int_account_health_base`, which densifies the grain from a date spine bounded per account, so
  subscription coverage is guaranteed by construction rather than by the seed happening to be
  daily. The daily seed is still what makes the numbers realistic, but it is no longer load-bearing
  for the test to pass.
- **No `database:` key on the `raw` source** — the doc's source points at a separate
  `raw_db` database. Postgres can't join across databases without `dblink`/`postgres_fdw`, so
  raw tables live in schema `pluralsight_raw` in the *same* database as everything else, and
  `macros/generate_schema_name.sql` forces that schema name to be used verbatim (dbt's default
  behavior would otherwise prefix it with the target schema, e.g. `analytics_pluralsight_raw`).
- **`dbt_utils` isn't installed** — `dbt deps` can't reach `hub.getdbt.com` from this machine
  (SSL cert verification fails, likely a corporate proxy). `generate_surrogate_key` and
  `unique_combination_of_columns` are reimplemented as local macros
  (`macros/generate_surrogate_key.sql`, `macros/generic_tests/unique_combination_of_columns.sql`)
  with the same behavior. If you fix the network/cert issue later, swapping back to the real
  `dbt_utils` package is a drop-in change.
- **`models/metricflow_time_spine.sql` + `models/_time_spine.yml`** *(both since removed when
  MetricFlow was retired for Cube Core; the spine model survives as `date_spine`)* — dbt 1.11's Semantic Layer
  requires a time-spine model to exist before it will parse any `semantic_models:`/`metrics:`
  config at all. Not in the doc (this requirement postdates it); added the minimal version.
- **`metrics:` needs a `label` on every entry**, and a `ratio` metric's numerator/denominator
  must reference other *metrics*, not measures directly, in this dbt version — so
  `seat_activation_rate` is defined on top of two `simple` metrics (`seats_activated`,
  `seats_licensed`) rather than pointing straight at the measures.
- **Generic test YAML uses the new `arguments:` nesting** (dbt 1.11 deprecates top-level
  test arguments in favor of nesting them under `arguments:`) to avoid deprecation warnings.
- The `not_null` test's `where` config on `fct_account_health_daily.seats_licensed` uses
  `{{ target.schema }}.dim_account` instead of `{{ ref('dim_account') }}` — this dbt version's
  generic-test config parser doesn't render `ref()` inside a `where` string (it errors with
  "the macro 'ref' is undefined"), even though `ref()`-in-`where` is the documented pattern.
  `target.schema` is a plain variable, not a macro call, so it renders fine and is
  schema-portable if you ever repoint the profile.
- **Date-range joins to the SCD2 dimension cast to `::date`, not raw timestamps** — comparing a
  subscription snapshot's calendar date directly against an account version's
  `effective_start_date` timestamp excluded that version's first calendar day (midnight is before
  an 08:00 effective-start timestamp). Casting both sides to `::date` fixes it; worth knowing as a
  general SCD2 gotcha, not specific to this dataset.

  The rule is narrower than "always cast," which is worth being precise about: cast **only when the
  fact's date column is a `date` and the SCD2 boundary is a `timestamp`**. Five models need it —
  `int_subscriptions_with_account`, `int_bookings_with_account`,
  `int_seat_assignments_with_account`, `int_account_health_base`, and
  `fct_skill_readiness_monthly` — because they join on a plain date. Three deliberately do not:
  `int_learning_events_with_account`, `int_assessment_attempts_with_account`, and
  `int_campaign_responses_with_account` all join on a *timestamp* (`event_ts`, `attempt_ts`,
  `response_ts`), where the raw comparison is already correct and casting to `::date` would
  actively introduce the opposite bug at a version boundary — an event at 09:00 on the changeover
  day would match both versions. Same idiom in five places is an argument for a macro; the three
  exceptions are the argument against making it automatic.
