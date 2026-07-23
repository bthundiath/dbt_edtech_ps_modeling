# dbt EdTech PS Modeling — Pluralsight interview prep

A working dbt project built from `dbt-project-example-2026-07-22.md` (Round 2 prep for the
Pluralsight dbt modeling session), then extended with a "core trio" of dimensions/facts drawn
from the bigger `case-study-pluralsight-dir-ae-ai-2026-07-14.md` bus matrix. Staging →
intermediate → marts, with a Type 2 SCD account dimension, a Type 1 learner dimension, a plain
conformed content dimension, two incremental facts with a merge strategy, one plain-table fact,
and a ratio metric in the semantic layer.

## Environment

- Postgres 15, database `edtech_ps_modeling` (created fresh for this project)
- Schema `pluralsight_raw` — raw source tables, loaded via `dbt seed`
- Schema `analytics` — everything dbt builds (staging views through marts)
- dbt profile `dbt_edtech_ps_modeling` added to `~/.dbt/profiles.yml`, target `dev`

## Running it

```
dbt seed          # loads seeds/*.csv into pluralsight_raw.*
dbt run           # builds staging -> intermediate -> marts
dbt test          # 43 tests, all passing (generic + one singular test)
dbt source freshness
```

Run seed/run/test **in that order**, not `dbt build`. The seeds happen to populate the same
tables the staging models read via `source()`, and dbt's DAG doesn't know a seed feeds a
source (only `ref()`/`source()` lineage between models is tracked) — so `dbt build` can race
a `--full-refresh` seed reload against a source-based test and hit "relation does not exist".
Running the three commands separately avoids it entirely.

To re-exercise the incremental merge logic: insert a row into `pluralsight_raw.learning_events`
with a new `event_id` and a recent `event_ts`, then `dbt run --select fct_learning_event` —
you'll see `MERGE 1` in the log instead of a full rebuild.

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
  `fct_account_health_daily` full-outer-joins usage and subscription on exact `date_day`
  equality — that only produces non-null `seats_licensed` on days a subscription snapshot
  exists for that account. A sparse (e.g. quarterly) cadence left most usage-only days with a
  null `seats_licensed`, which broke the mart's `not_null` test. Generated one row per account
  per calendar day instead (`seats_activated` ramps linearly toward the licensed count) — see
  the (deleted, one-off) generation script; the seed CSV itself is the artifact that matters.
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
- **`models/metricflow_time_spine.sql` + `models/_time_spine.yml`** — dbt 1.11's Semantic Layer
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
- **`int_accounts_scd2` / `int_subscriptions_with_account` join on `::date`, not raw
  timestamps** — comparing a subscription snapshot's calendar date directly against an
  account version's `effective_start_date` timestamp excluded that version's first calendar
  day (midnight is before an 08:00 effective-start timestamp). Casting both sides to `::date`
  fixes it; worth knowing as a general SCD2 gotcha, not specific to this dataset.

## The "core trio" extension — dim_learner, dim_content, fct_assessment_attempt

Added to rehearse the bigger case study's bus matrix hands-on, not just the fundamentals doc.
Picked deliberately for pattern variety rather than coverage:

- **`dim_learner`** (Type 1, overwrite) — `int_learners_type1.sql` collapses raw learner
  change-events down to the latest row per `learner_id` with `row_number()`, in direct contrast
  to `int_accounts_scd2.sql`'s "keep every version" approach. The seed data makes the case
  study's own justification concrete: `L1002` moves from account 1001 to account 1002
  partway through (a contractor/M&A-style move). `dim_learner` now shows their *current*
  account as 1002 — but `fct_learning_event` rows for `L1002` from before the move still
  resolve to account 1001's SCD2 version, because that fact stamps `account_id` straight off
  the raw event at event time and never looks up `dim_learner`. That's what makes Type 1 safe
  here: verify it yourself with
  `select e.event_id, d.account_id from fct_learning_event e join dim_account d using (account_sk) where e.learner_id = 'L1002'`.
- **`dim_content`** — a plain conformed dimension, no intermediate step at all (nothing to
  join or historize). Carries a `product_line` attribute so cross-product reporting is a
  `group by`, not a UNION across marts — same idea the case study names for its own
  `dim_content`. `fct_learning_event.content_id` now has a `relationships` test against it.
- **`fct_assessment_attempt`** — one row per attempt, single 0–300 score (the case study is
  explicit that a pre/post-pair grain breaks on a third attempt). Resolved to `account_sk` via
  the same date-range join pattern used twice already
  (`int_assessment_attempts_with_account.sql`), so that join idiom gets a third rep. Plain
  `table` materialization instead of incremental — a deliberate contrast with
  `fct_learning_event`: materialization strategy tracks data volume, not just "is it a fact
  table." `skill_name` is denormalized onto the fact rather than joined to a `dim_skill`,
  since that would need a `skill_framework_map` many-to-many bridge table — a distinct pattern,
  left for a future pass. The seed data mirrors the case study's own worked example almost
  exactly: `L2001` attempts "Incident Response" twice (scores 96, then 187) — the
  skill-readiness-delta the case study describes as "computed downstream" is a `first_value`/
  `last_value`-over-window exercise on top of this fact, intentionally not built yet.
- **`tests/assert_assessment_scores_in_range.sql`** — a singular test (a plain `.sql` file
  that must return zero rows), as distinct from every other test in this project, which is a
  generic test (a reusable macro parameterized via YAML).

## Sample data shape

4 accounts (`stg_accounts`), each with 1–3 SCD2 versions (tier and/or business-unit changes),
40 learning events across them, and one row per account per calendar day in `subscriptions`
(seats_activated ramping up over time) so `fct_account_health_daily` has full daily coverage.
Source `_loaded_at` values are fixed at seed time, so `dbt source freshness` will start failing
a day or so after you load it — re-run `dbt seed` (or bump the `_loaded_at` column) to refresh it.
