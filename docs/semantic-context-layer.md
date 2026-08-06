# Semantic & context layer: options, decision, and what the decision cost

**Status: implemented.** Cube Core is running in front of this project's Postgres; see
[../cube/README.md](../cube/README.md) to run it. This document was originally a
recommendation, and two of its load-bearing claims turned out to be wrong. Both are corrected
below rather than deleted, because the corrections are the useful part.

Stack this was written for: Snowflake, dbt Core, Tableau. Stack it was implemented against:
Postgres, dbt Core, `psql` standing in for Tableau. Nothing in the argument depends on which
warehouse it is — that is most of the point.

## The problem

A semantic layer has two halves: **definitions** (what does `active_learner` mean, what is the
grain of `total_bookings`) and **serving** (how a client — Tableau, an LLM agent, a notebook —
actually queries it). Get definitions and serving from different, independently-maintained
places and they drift: two "active learner" counts, both defensible, both wrong to reconcile.

The constraint here is dbt **Core**, not dbt Cloud — the hosted dbt Semantic Layer query API
(GraphQL/JDBC, what the Tableau connector talks to) is a dbt Cloud feature. Anything built on
Core alone has to solve serving itself.

## Options considered

| Option | Definitions live in | Serves BI via | Serves AI agents via | License |
|---|---|---|---|---|
| **A. dbt Cloud Semantic Layer** | dbt `semantic_models`/`metrics` | Native Tableau connector (JDBC) | dbt MCP server | Definitions OSS; serving is commercial |
| **B. Snowflake Cortex Semantic Views** | Snowflake `CREATE SEMANTIC VIEW` DDL | Live SQL connection | Cortex Analyst | Proprietary to Snowflake |
| **C. dbt Core + Cube Core** | **Cube** (see correction 1) | Cube's Postgres-compatible SQL API | Cube REST + a small MCP shim (see correction 2) | Apache 2.0, self-hosted |
| **D. Malloy** | Malloy semantic files | Immature — no native Tableau path | Emerging | Open source, young ecosystem |

**Why not A** — the only way to get the Tableau connector and hosted query API is paying for dbt
Cloud, the exact lock-in the open-source constraint rules out.

**Why not B** — zero extra infra and a strong NL-to-SQL story, but the semantic view DDL is
Snowflake-proprietary. Nothing else can read it, so it becomes a second hand-maintained
definition beside dbt's — the drift problem again — and it welds metric definitions to one
warehouse.

**Why not D** — the most interesting long-term open bet, with no mature Tableau integration
today. Re-evaluate in 12–18 months.

**Chosen: C.**

---

## Correction 1 — Cube does not import dbt metrics

> The original text: *"Cube has a native dbt integration that reads `manifest.json`/the semantic
> model definitions and generates its schema automatically … it's generated from the same source
> dbt already produces (`target/semantic_manifest.json`)."*

This is false, and it was the entire basis for the "generation, not duplication" claim.

- `cube_dbt` reads **`manifest.json`** — dbt's *physical model* metadata — and renders cubes with
  dimensions generated from columns.
- It has **no reader for `semantic_manifest.json`**. Cube's docs are explicit that measures are
  not imported; they are authored in Cube.
- The integration that once read dbt's legacy `metrics:` spec was **deprecated in October 2023**
  and predates MetricFlow entirely.

So generation covers the table and dimension layer only. The metric layer would genuinely have
become a second hand-maintained definition — precisely what this document set out to prevent.

**Decision: retire MetricFlow and make Cube the single home for metrics.** dbt keeps doing what
it is unambiguously good at — modelling, testing, lineage — and stops half-owning a metric layer
it cannot hand over. There is still exactly one definition of every metric; it lives in Cube.

`models/semantic_models/account_health.yml` and `models/_time_spine.yml` are gone.
`metricflow_time_spine` survived as `date_spine`, because two models had come to depend on it as
a real date spine — it outlived the requirement that created it.

### What that cost: semi-additivity

MetricFlow could *declare* that a measure is semi-additive:

```yaml
non_additive_dimension: { name: date_day, window_choice: max, window_groupings: [account] }
```

That one block is what turned December's `seats_licensed` from 20,615 back into the true 665.
**Cube has no equivalent**, and every obvious workaround is wrong — `type: max` gives the right
answer for one account on one day and the wrong one the moment you roll up across accounts.

The semantics had to move out of the serving layer and into the data: `int_account_health_base`
now computes an `is_month_end` flag marking each account's closing snapshot, and Cube defines
`seats_licensed_eom` as a sum *filtered* to that flag. A filtered sum over one row per account
per month is genuinely additive, so it is correct at month grain — verified at 665.

This is a real loss of expressiveness, and worth stating plainly: a declarative property of a
measure became an explicitly modelled column that a future contributor has to know about. It is
the price of the consolidation, and it is cheaper than maintaining two metric layers — but it is
not free, and anyone repeating this decision should know they are paying it.

## Correction 2 — Cube's MCP server is Cloud-only

> The original text: *"AI agents … query Cube's REST/GraphQL/MCP endpoint."*

Cube Core ships SQL (Postgres wire protocol), REST, and GraphQL. **MCP is a Cube Cloud feature
on Premium and Enterprise plans.**

The rest of the claim holds, so the gap was closed by building the missing piece:
[`cube/mcp/server.py`](../cube/mcp/server.py), ~80 lines over Cube's REST API, exposing
`list_metrics` and `query_metrics`. An agent asks for `seat_activation_rate` by name and cannot
write SQL, invent an aggregation, or use a different definition than Tableau gets. That the shim
is this small is itself the argument: REST plus a governed catalogue is most of what MCP is.

---

## Drift prevention, as actually built

The original four items assumed a generation pipeline that does not exist. Replaced with what is
running:

1. **One canonical source per layer.** Tables, columns and dimensions: dbt. Metrics: Cube.
   Neither hand-copies the other's half.
2. **Generation is a committed, reviewable step.** `python cube/generate.py` renders
   `cube/model/*.yml` from dbt's manifest. Because the output is committed, a dbt change shows up
   as a diff in review rather than as runtime behaviour nobody saw.
3. **CI check on staleness.** `python cube/generate.py --check` exits non-zero if the committed
   model no longer matches dbt's manifest. This is the item that could not have been implemented
   under the original in-container design.
4. **Parity check on values.** `python cube/tests/test_parity.py` computes six metrics twice —
   once through Cube's REST API, once as plain SQL against the marts — and asserts they agree.
   The original proposal diffed `dbt sl query` against Cube to catch two definitions diverging;
   with one definition that comparison no longer exists. What can still drift is Cube's model
   going stale against the tables underneath it: a renamed column, a filter that stops matching,
   a join that starts fanning out. Each leaves Cube answering confidently and wrongly, and no
   dbt test would notice.

## The unplanned dividend: documentation became wiring

`as_dimensions()` emits only columns declared in dbt YAML, and dimension types come from
`data_type`. Undeclared columns simply do not exist in Cube; missing `data_type` renders every
dimension as `string`, including dates — which silently removes every time dimension and with it
all time grouping and rolling windows.

`fct_skill_readiness_monthly` was the only cube that generated correctly on the first attempt,
because its **enforced contract** had already forced every column and type to be declared. The
contract was added for downstream-consumer safety. Making the serving layer work turned out to be
a second dividend, and it converts "we should document our columns" from a virtue into a build
dependency.

## Still open

- **Hosting.** Cube runs in Docker locally. Production placement (same VPC as the warehouse,
  or Cube Cloud to de-risk) is undecided.
- **Pre-aggregations.** Cube's caching engine is untouched. At 1,356 rows there is nothing to
  cache; at Snowflake scale this is where the cost story lives.
- **Tableau, actually.** The SQL API is verified with `psql`, which speaks the same protocol,
  but no Tableau workbook has been pointed at it. Incremental per-workbook migration vs. a
  single cutover is still an open question.
- **Access control.** Cube supports row-level security via `query_rewrite`; nothing is configured,
  so every consumer sees every account. That has to change before this serves more than one team.
- **Ownership.** Cube is a service someone has to operate. Most likely the same owners as this
  dbt project, per the single-source-of-truth principle.
