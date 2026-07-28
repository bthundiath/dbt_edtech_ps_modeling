# dbt EdTech PS Modeling — Pluralsight interview prep

A working dbt project built from `dbt-project-example-2026-07-22.md` (Round 2 prep for the
Pluralsight dbt modeling session), then extended with dimensions/facts drawn from the bigger
`case-study-pluralsight-dir-ae-ai-2026-07-14.md` bus matrix. Staging → intermediate → marts,
with a Type 2 SCD account dimension, a Type 1 learner dimension, a plain conformed content
dimension, an accumulating-snapshot fact, a periodic-snapshot fact, a transactional fact with
an incremental merge strategy, a plain-table fact, a `dbt snapshot` alongside the manual SCD2
for contrast, and a ratio metric in the semantic layer. Further extended with the case study's
skill taxonomy (`dim_skill` + a `skill_framework_map` many-to-many bridge) and GTM/sales domain
(`dim_contract` + `fct_bookings`), plus a self-invented marketing domain (`dim_campaign` +
`fct_campaign_response`) not in the source doc — see the skill/sales/marketing section further
down.

## Environment

- Postgres 15, database `edtech_ps_modeling` (created fresh for this project)
- Schema `pluralsight_raw` — raw source tables, loaded via `dbt seed`
- Schema `analytics` — everything dbt builds (staging views through marts)
- dbt profile `dbt_edtech_ps_modeling` added to `~/.dbt/profiles.yml`, target `dev`

## Running it

```
dbt seed          # loads seeds/*.csv into pluralsight_raw.*
dbt run           # builds staging -> intermediate -> marts
dbt test          # 87 tests, all passing (generic + one singular test)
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
  table." At this point in the build `skill_name` was still denormalized onto the fact rather
  than joined to a `dim_skill` — that would need a `skill_framework_map` many-to-many bridge
  table, a distinct pattern left for a future pass. That pass happened; see the skill/sales/
  marketing extension section below for the `skill_id` FK and bridge table that replaced it.
  The seed data mirrors the case study's own worked example almost exactly: `L2001` attempts
  "Incident Response" twice (scores 96, then 187) — the skill-readiness-delta the case study
  describes as "computed downstream" is a `first_value`/`last_value`-over-window exercise on
  top of this fact, intentionally not built yet.
- **`tests/assert_assessment_scores_in_range.sql`** — a singular test (a plain `.sql` file
  that must return zero rows), as distinct from every other test in this project, which is a
  generic test (a reusable macro parameterized via YAML).

## Accumulating snapshot vs. periodic snapshot — `fct_content_progress` and `fct_learner_engagement_daily`

Two more facts, picked specifically to sit side by side and be different:

- **`fct_content_progress`** (accumulating snapshot) — grain: learner × content. `started_at`,
  `last_activity_at`, `completed_at` get overwritten *in place* on the same row as a learner
  progresses, rather than a new row being appended per event. The incremental logic
  (`changed_keys` in the model) finds which `(learner_id, content_id)` keys have new activity by
  comparing each event against **that key's own** stored `last_activity_at` via a self-join
  against `{{ this }}` — not a single global watermark across the whole table. That distinction
  isn't cosmetic: a first draft used `event_ts > (select max(last_activity_at) from {{ this }})`
  (one global cutoff for every key), and it silently dropped a real, correctly-dated completion
  event for `L1002`/`C102` because some *other* learner/content pair already had a later
  `last_activity_at` — the global watermark had moved past that event's date even though its own
  key hadn't. Reproduce it yourself: insert a `completion` event for a key whose
  `last_activity_at` is well behind the fact's current `max(last_activity_at)`, run
  `dbt run --select fct_content_progress` (no `--full-refresh`), and confirm the row updates in
  place with `select count(*) from analytics.fct_content_progress` staying the same. Once a key
  is flagged as changed, its aggregates are recomputed over its **full** event history (not just
  the new event) — necessary so `started_at` never gets clobbered by a later date.
- **`fct_learner_engagement_daily`** (periodic snapshot) — grain: learner × day. A new row
  appears every day a learner is active; existing rows are never revised. Same rollup idiom as
  `fct_account_health_daily`, one grain lower — deliberately not a new pattern, just a second rep
  of "aggregate the transactional fact into a daily grain" with a single global watermark
  (`where event_ts > (select max(date_day) from {{ this }})`), which is the standard, accepted
  incremental approach for this pattern (periodic snapshots assume forward-moving load order;
  accumulating snapshots, which promise to reflect a milestone *whenever* it's learned about,
  are the ones that need the per-key comparison above).

## `dbt snapshot` vs. manual SCD2 — a contrast, side by side

`int_accounts_scd2.sql` resolves SCD2 with plain window functions because `raw.accounts`
is already a change-event stream — one row per account *per historical change*, each with its
own `source_updated_at`. The history already exists in the raw data; there's nothing to capture
over time, only to shape (surrogate key, effective-date range, `is_current`). Recomputable in
full from source on every run, which is why it's a plain view.

`dbt snapshot` solves a different problem: a source that only ever shows *current* state,
overwritten in place (a live operational table replica — Fivetran/CDC off a mutable Postgres
or Salesforce table, say). There, dbt has to build history itself, run over run, by diffing the
table's current row against the last-captured one. `raw.accounts_current`
(`seeds/raw_accounts_current.csv`) and `snapshots/snap_accounts_current.sql` simulate exactly
that, side by side with the manual approach on the same account data:

```
dbt seed --select raw_accounts_current   # loads today's current-state row per account
dbt snapshot                             # first run: 4 rows, all dbt_valid_to IS NULL
```

Then simulate the source system changing in place and re-run:

```sql
update pluralsight_raw.accounts_current
set account_tier_cd = 'Professional', seats_licensed_ct = 60, source_updated_at = '2026-01-10 11:00:00'
where acct_id = 1003;
```

```
dbt snapshot                             # second run: INSERT 0 1 -- only the changed row
```

`snapshots.snap_accounts_current` now has 5 rows: 1001/1002/1004 untouched (still one open row
each), and 1003 with its old `Starter` row closed (`dbt_valid_to = 2026-01-10 11:00:00`) and a
new open `Professional` row from that instant — history dbt built across two separate runs,
not derived in one pass the way `int_accounts_scd2` is. The practical tell for an interview:
ask whether the source only exposes current state, or already hands you the change log —
current-state-only → `dbt snapshot`; already-a-change-log → resolve it with window functions.

## The skill, sales, and marketing extension — `dim_skill`, `dim_contract`/`fct_bookings`, `dim_campaign`/`fct_campaign_response`

Three more pieces of the case study's bus matrix, picked to round out the parts of the model
the core trio and the two snapshot facts hadn't touched yet: the skill taxonomy, the sales/GTM
side beyond subscriptions, and (going past the doc entirely) a marketing domain.

- **`dim_skill` / `skill_framework_map`** — the case study is explicit that a flat mapping
  column on `dim_skill` can't work, because one skill legitimately maps to several frameworks
  at once (Incident Response → NIST NICE, DCWF, *and* SANS Critical Skills simultaneously, all
  three in the seed data). That's a many-to-many, so it's a bridge table, not a column. This is
  also the "future pass" the core-trio section originally deferred: `fct_assessment_attempt`
  denormalized `skill_name` straight from the raw text because no `dim_skill` existed yet. Now
  it does, so the fact carries a real `skill_id` FK instead — resolved in
  `int_assessment_attempts_with_account` by joining the raw skill-name text against
  `stg_skills`, the same "raw source only gives you descriptive text, conform it once upstream"
  idea already used for `account_sk` resolution, applied to a second dimension in the same model.
- **`dim_contract` / `fct_bookings`** — the GTM domain beyond the subscription snapshot.
  `dim_contract` is a plain conformed dim (term, dates, tier purchased) — a signed contract
  doesn't change shape the way an account's tier does, so no SCD2 here, just one row per
  `contract_id`. `fct_bookings` is one row per booking line, typed `new_business` / `expansion`
  / `contraction` / `renewal`, resolved to `account_sk` via the same date-range join used
  everywhere else (cast to `::date` on both sides, same gotcha as `int_subscriptions_with_account`
  — `booking_date` is a plain date, not a timestamp). Per the case study: churn is a
  lapsed-renewal *convention* (a contract whose renewal window closes with no matching renewal
  booking), not a booking type of its own — there's no literal churn row stored anywhere here.
- **`dim_campaign` / `fct_campaign_response`** — marketing isn't in the case study doc at all;
  this is a self-invented extension in the same spirit as the doc's own supply-side section,
  built to rehearse the bus-matrix shape a third time rather than to model anything the source
  material actually specifies. `fct_campaign_response` is one row per account's response to a
  campaign touch (`registered` / `attended` / `clicked` / `converted`), `account_sk` stamped at
  response time via the now-familiar date-range join, `dim_campaign` a plain conformed dim
  alongside it. If this were taken further, the natural next question is whether a campaign
  response should feed `fct_account_health_daily` as a leading indicator — deliberately not done
  here, the same "don't scope-creep the flagship deliverable" call the doc makes about
  instructor rollups.

## Sample data shape

4 accounts (`stg_accounts`), each with 1–3 SCD2 versions (tier and/or business-unit changes),
40 learning events across them, and one row per account per calendar day in `subscriptions`
(seats_activated ramping up over time) so `fct_account_health_daily` has full daily coverage.
Plus 6 skills / 8 skill-framework mappings, 7 contracts / 10 bookings across the same 4
accounts, and 4 campaigns / 8 campaign responses for the skill/sales/marketing extension —
small on purpose, enough to exercise the joins and relationship tests without another
subscriptions-scale generation script. Source `_loaded_at` values are fixed at seed time, so
`dbt source freshness` will start failing a day or so after you load it — re-run `dbt seed`
(or bump the `_loaded_at` column) to refresh it.
