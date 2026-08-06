# Modelling patterns, and why each one is here

The point of this project was never coverage for its own sake — each pattern was picked to sit
*next to* a different one and be visibly different from it. This doc is the reasoning behind each
choice, in the order they were built.

The pairs worth knowing:

| Contrast | Where |
|---|---|
| SCD Type 2 vs. Type 1 | `int_accounts_scd2` vs. `int_learners_type1` |
| `dbt snapshot` vs. hand-rolled SCD2 | `snap_accounts_current` vs. `int_accounts_scd2` |
| Accumulating vs. periodic snapshot | `fct_content_progress` vs. `fct_learner_engagement_daily` |
| Incremental vs. plain table, same fact shape | `fct_learning_event` vs. `fct_assessment_attempt`; `fct_content_progress` vs. `fct_seat_assignment` |
| Three incremental watermarks | global (`fct_learner_engagement_daily`), per-key self-join (`fct_content_progress`), lookback (`fct_account_health_daily`) |
| Unweighted vs. weighted bridge | `skill_framework_map` vs. `role_skill_map` |
| Denormalised attribute vs. conformed FK | `dim_content.skill_area` vs. `dim_learner.role_id` |

For the patterns added in the fidelity pass — the weighted bridge, the readiness carry-forward, the
seat-assignment accumulating snapshot — see
[pluralsight-fidelity-review.md](pluralsight-fidelity-review.md).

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
  marketing extension section at the end of this doc for the `skill_id` FK and bridge table that
  replaced it.
  The seed data mirrors the case study's own worked example almost exactly: `L2001` attempts
  "Incident Response" twice (scores 96, then 187) — the skill-readiness-delta the case study
  describes as "computed downstream." **Built in the fidelity pass** as
  `fct_skill_readiness_monthly`, and the prediction in this paragraph was wrong in an instructive
  way: it isn't a `last_value`-over-window exercise, because Postgres has no `IGNORE NULLS` and a
  plain `last_value` over a sparse monthly grid returns null for every month without an attempt.
  The carry-forward needs a running count of non-nulls as an island key instead.
- **`tests/assert_assessment_scores_in_range.sql`** — the project's first singular test (a plain
  `.sql` file that must return zero rows), as distinct from a generic test (a reusable macro
  parameterized via YAML). There are five now: this one, plus non-negative minutes, readiness IQ in
  range, role targets populated, and monotonic seat milestones. Singular tests earn their place
  where the assertion is about a *relationship between columns* rather than a property of one, and
  where no `dbt_utils` generic (`accepted_range`, `expression_is_true`) is available to lean on.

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
  appears every day a learner is active; existing rows are never revised. Originally written as a
  second rep of the same rollup idiom `fct_account_health_daily` used, one grain lower —
  deliberately not a new pattern — with a single global watermark
  (`where event_ts > (select max(date_day) from {{ this }})`). That is the standard, accepted
  incremental approach for this pattern: periodic snapshots assume forward-moving load order, while
  accumulating snapshots, which promise to reflect a milestone *whenever* it's learned about, are
  the ones needing the per-key comparison above.

  It is now the *only* model using that plain watermark, and the divergence is the point.
  `fct_account_health_daily` moved to a dense spine with a **lookback** window in the fidelity
  pass, because it grew genuine rolling-window columns and a rolling window cannot be computed
  under a forward-only watermark — the first 29 new days need history the watermark excludes.
  `fct_learner_engagement_daily` has no rolling columns, so the simple watermark is still correct
  for it. Three incremental strategies now sit side by side for comparison: global watermark here,
  per-key self-join in `fct_content_progress`, lookback in `fct_account_health_daily`.

  It also gained `minutes_viewed` and an explicit `on_schema_change='fail'` — see the fidelity
  pass for why the missing config was more dangerous than the missing column.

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
