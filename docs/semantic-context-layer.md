# Semantic & context layer: options and recommendation

Stack today: Snowflake, dbt Core, Tableau. One MetricFlow semantic model already exists
(`models/semantic_models/account_health.yml`). This doc covers how to serve consistent metrics to
Tableau *and* to AI agents without maintaining two definitions of the same number.

## The problem

A semantic layer has two halves: **definitions** (what does `active_learner` mean, what's the grain
of `total_bookings`) and **serving** (how a client — Tableau, an LLM agent, a notebook — actually
queries it). Get definitions and serving from different, independently-maintained places and they
drift: two "active learner" counts, both defensible, both wrong to reconcile. The constraint on this
project specifically is dbt **Core**, not dbt Cloud — the hosted dbt Semantic Layer query API
(GraphQL/JDBC, what the Tableau connector talks to) is a dbt Cloud feature. Anything built on Core
alone has to solve serving itself.

## Options considered

| Option | Definitions live in | Serves Tableau via | Serves AI agents via | License |
|---|---|---|---|---|
| **A. dbt Cloud Semantic Layer** | dbt `semantic_models`/`metrics` | Native Tableau connector (JDBC) | dbt MCP server | Definitions OSS; serving is commercial (dbt Cloud) |
| **B. Snowflake Cortex Semantic Views** | Snowflake-native `CREATE SEMANTIC VIEW` DDL | Live SQL connection | Cortex Analyst (native NL→SQL) | Proprietary to Snowflake |
| **C. dbt Core + Cube Core** | dbt `semantic_models` (unchanged) | Cube's Postgres-compatible SQL API | Cube's REST/GraphQL + MCP endpoint | Fully open source, self-hosted |
| **D. Malloy** | Malloy semantic files | Immature — no native Tableau path | Emerging | Open source (Google), young ecosystem |

### Why not A
Keeps you on Core's actual metric engine (MetricFlow) but the only way to get the Tableau connector
and hosted query API working is paying for dbt Cloud — the exact vendor lock-in the "stay open
source" constraint rules out.

### Why not B
Zero extra infra since you're already on Snowflake, and Cortex Analyst is a strong NL-to-SQL story.
But the semantic view DDL is Snowflake-proprietary — nothing else can read it, and it becomes a
second, hand-maintained definition sitting next to dbt's, which is precisely the drift problem from
the earlier discussion. Also locks metric definitions to this one warehouse.

### Why not D
Malloy is the most interesting long-term open bet (built by the original LookML author, now
Google-backed and open source), but it has no mature Tableau integration today and a much smaller
ecosystem. Worth re-evaluating in 12–18 months, not a bet to make now.

## Recommendation: Option C — dbt Core definitions + Cube Core for serving

Keep MetricFlow as the **only** place metrics are defined — no change to how `account_health.yml`
and future semantic models are authored. Add **Cube Core** (self-hosted, open source) as the serving
layer in front of Snowflake:

- Cube has a native dbt integration that reads `manifest.json`/the semantic model definitions and
  generates its schema automatically — it does not become a second hand-maintained definition, it's
  generated from the same source dbt already produces (`target/semantic_manifest.json`).
- Tableau connects to Cube's Postgres-compatible SQL API as a live data source — no dbt Cloud
  required.
- AI agents (Claude, internal copilots) query Cube's REST/GraphQL/MCP endpoint instead of writing
  raw SQL against the marts, so they inherit the same governed metric definitions Tableau uses.
- Because Cube sits between the warehouse and every consumer, Snowflake or Tableau could be swapped
  later without redefining a single metric.

**Trade-off accepted:** this adds a service you operate yourselves — Cube needs hosting and a cache
layer, versus a fully managed offering from Snowflake or dbt Cloud. That operational cost is the
price of not being locked to either vendor's roadmap or pricing, which is the stated priority.

## Drift prevention (the governance this buys you)

1. **One canonical source:** dbt `semantic_models` — nothing else is hand-authored.
2. **Generation, not duplication:** Cube's schema is generated from the dbt manifest in CI on every
   merge to `main`; nobody edits Cube's schema files directly.
3. **CI check:** fail the build if the generated Cube schema differs from what's currently deployed,
   catching any manual bypass of the pipeline.
4. **Nightly reconciliation:** run one or two key metrics (e.g. `total_bookings`) through both
   `dbt sl query` and the live Cube endpoint, diff the values, alert on mismatch — catches logic
   drift that a textual diff wouldn't (aggregation or filter semantics diverging even when
   definitions look identical).

## Open questions before implementation

- Hosting target for Cube (same VPC/account as Snowflake, or a managed Cube Cloud trial first to de-risk).
- Whether Tableau workbooks currently on Snowflake live connections migrate to Cube incrementally
  (per-workbook) or in one cutover.
- Which team owns the Cube service operationally — likely the same owners as this dbt project, per
  the "single source of truth" principle.
