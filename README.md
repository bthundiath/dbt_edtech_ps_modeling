# dbt EdTech PS Modeling — Pluralsight interview prep

A working dbt + Postgres project modelling Pluralsight's business: staging → intermediate → marts,
with the full set of Kimball fact and dimension patterns deliberately placed side by side so each
one contrasts with its neighbour.

Built in two passes. The first worked through a dbt modelling walkthrough and a larger case-study
bus matrix, producing the SCD2/Type-1 dimensions, the four fact shapes, the skill taxonomy, and the
GTM and marketing domains. The second reviewed all of it against **Pluralsight's actual business** —
a different question from whether the dbt is any good — and found the model was a generic B2B-SaaS
usage warehouse wearing EdTech nouns: no `minutes_viewed` (their consumption currency), no Role IQ,
no readiness/skills-gap fact, two rolling-window columns that weren't rolling, seat measures summed
across days, and a null-unsafe SCD2. That pass added the **seats sold → seats assigned → learners
assessed → role readiness → account health** spine and the governance around it.

**44 models · 146 tests · 15 seeds · 1 snapshot · Cube Core serving 9 cubes and 29 measures**

## Where things are

This README is orientation only. The reasoning lives in `docs/`:

| Doc | What's in it |
|---|---|
| **[docs/bus-matrix.md](docs/bus-matrix.md)** | The matrix the project is *about* but had never drawn — processes down, conformed dimensions across, before and after the readiness spine. The conformance counts are the interesting part: `dim_skill` went from 1 of 8 facts to 2 of 10, which for a company selling skill readiness was the headline gap. |
| **[docs/pluralsight-fidelity-review.md](docs/pluralsight-fidelity-review.md)** | The review against Pluralsight's real business: every finding, which defects were real, what was fixed and how, and what was descoped on purpose with a one-line answer each. Start here if you only read one. |
| **[docs/patterns.md](docs/patterns.md)** | Why each modelling pattern is here and what it contrasts with — SCD2 vs. Type 1, `dbt snapshot` vs. hand-rolled, accumulating vs. periodic, three different incremental watermarks, weighted vs. unweighted bridges. |
| **[docs/build-notes.md](docs/build-notes.md)** | Deviations from the source doc, and the gotchas that cost real time (no `dbt_utils`, the `::date` SCD2 join rule and its three exceptions, `ref()` not rendering inside a test `where`). |
| **[docs/semantic-context-layer.md](docs/semantic-context-layer.md)** | Why the semantic layer is Cube Core and not dbt Cloud or Snowflake semantic views — including two claims in the original recommendation that turned out to be wrong, and what retiring MetricFlow cost. |
| **[cube/README.md](cube/README.md)** | Running Cube: generation from dbt's manifest, the SQL API for BI, the MCP shim for agents, and the things that cost time getting there. |

## Environment

- Postgres 15, database `edtech_ps_modeling` (created fresh for this project)
- Schema `pluralsight_raw` — raw source tables, loaded via `dbt seed`
- Schema `analytics` — everything dbt builds (staging views through marts)
- dbt profile `dbt_edtech_ps_modeling` added to `~/.dbt/profiles.yml`, target `dev`

## Running it

```
dbt seed          # loads seeds/*.csv into pluralsight_raw.*
dbt run           # builds staging -> intermediate -> marts (44 models)
dbt test          # 146 tests, all passing (generic + 5 singular + 4 unit tests)
dbt source freshness

# the serving layer -- see cube/README.md
dbt parse                        # produces target/manifest.json
python cube/generate.py          # manifest -> cube/model/*.yml
cd cube && docker compose up -d  # SQL API on :15432, REST/playground on :4000
```

Two Windows-specific notes worth knowing before you debug them yourself:

- **`dbt seed --full-refresh` cascade-drops dependent views.** It issues `drop table ... cascade`,
  which takes every staging and intermediate view built on that seed with it. A following
  `dbt run --select <one_model>` then fails with "relation does not exist" and looks like a bug in
  the model. It isn't — just run `dbt run` unscoped after any `--full-refresh` seed.
- **The semantic layer is Cube Core, not MetricFlow.** `dbt parse`, then
  `python cube/generate.py`, then `docker compose up` in `cube/` — see
  [cube/README.md](cube/README.md). MetricFlow was retired; why, and what it cost, is in
  [docs/semantic-context-layer.md](docs/semantic-context-layer.md).

Run seed/run/test **in that order**, not `dbt build`. The seeds happen to populate the same
tables the staging models read via `source()`, and dbt's DAG doesn't know a seed feeds a
source (only `ref()`/`source()` lineage between models is tracked) — so `dbt build` can race
a `--full-refresh` seed reload against a source-based test and hit "relation does not exist".
Running the three commands separately avoids it entirely.

To re-exercise the incremental merge logic: insert a row into `pluralsight_raw.learning_events`
with a new `event_id` and a recent `event_ts`, then `dbt run --select fct_learning_event` —
you'll see `MERGE 1` in the log instead of a full rebuild.

## Sample data shape

**4 accounts** (`raw_accounts`, 8 rows = 1–3 SCD2 versions each, tier and/or
business-unit changes), **20 distinct learners** (21 rows — `L1002` appears twice, the move from
account 1001 to 1002), **25 content items**, **40 learning events** now carrying `minutes_viewed`,
and **1,356 subscription rows** — one per account per calendar day, `seats_activated` ramping
toward the licensed count.

Extensions, all small on purpose: 6 skills / 8 skill-framework mappings, 7 contracts / 10 bookings,
4 campaigns / 8 campaign responses, 15 assessment attempts, **12 roles / 18 role-skill targets**,
and **21 seat assignments**. Enough to exercise the joins and relationship tests without another
subscriptions-scale generation script.

The interesting rows are the edge cases, which are the whole reason the seeds aren't uniform:

| Rows | What they're for |
|---|---|
| `L2001`: Incident Response 96 → 187 | Skill IQ carry-forward, and why the month's *latest* attempt beats its highest |
| `L2004`, `L2006`: no Incident Response attempt | Never-assessed learners — a null readiness gap is the finding, not missing data |
| `L1006`, `L4005`: seats assigned, `first_login_dt` null | "Paid for and never touched" — the seat-funnel alert |
| `SA-002` → `SA-013` (`L1002`) | Seat deactivated and reissued at a new account when the learner moves |
| `SA-012` (`L2006`) | A seat used, then deactivated — distinct from never used |
| Account 1004 tier change on 2025-08-01 | The SCD2 boundary the rolling-window partitioning bug shows up at |
| Account 1001's two `account_sk` values | Type 1 vs. Type 2 divergence: `dim_learner` shows current account, facts keep historical |

Source `_loaded_at` values are fixed at seed time, so `dbt source freshness` will start failing a
day or so after you load it — re-run `dbt seed` (or bump the `_loaded_at` column) to refresh it.
