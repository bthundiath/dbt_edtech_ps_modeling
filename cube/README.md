# Cube Core — the serving layer

dbt models and tests the warehouse. Cube serves it: one definition of every metric, reachable
from a BI tool over Postgres wire protocol and from an AI agent over MCP, without either one
writing SQL against the marts.

Why Cube Core rather than dbt Cloud's Semantic Layer or Snowflake semantic views, and what was
wrong with the original plan, is in [../docs/semantic-context-layer.md](../docs/semantic-context-layer.md).

```
Postgres  analytics.*            <- dbt builds and tests this
    |
    v
Cube Core  (Docker, Apache 2.0)
    |-- model/     generated from dbt's manifest + measures authored here
    |-- SQL API    :15432  Postgres wire  -> Tableau, psql, any BI tool
    |-- REST       :4000/cubejs-api/v1    -> apps, and the MCP shim
    +-- GraphQL    :4000
                      ^
                      | HTTP + JWT
              mcp/server.py               -> Claude Code / Claude Desktop
```

## Running it

```bash
cp cube/.env.example cube/.env        # fill in CUBEJS_DB_PASS and CUBEJS_API_SECRET
pip install -r cube/requirements.txt

dbt parse                             # produces target/manifest.json
python cube/generate.py               # manifest -> cube/model/*.yml
cd cube && docker compose up -d       # playground on http://localhost:4000
```

**`dbt parse` before `generate.py` is the pipeline, not a nicety.** `target/` is gitignored, so
the manifest is a build artifact; the generated `model/*.yml` is committed so Cube can boot
without it. `python cube/generate.py --check` fails if the two have diverged — that is the CI
step.

## What is generated and what is not

| | Source | Editable by hand? |
|---|---|---|
| Cube name, `sql_table` | dbt manifest | no — regenerated |
| Dimensions (name, SQL, type, description) | dbt manifest | no — regenerated |
| Measures, joins, primary keys | `templates/*.yml.jinja` | **yes — this is where metrics live** |

Measures are not imported from dbt, and cannot be. Cube reads `manifest.json` (physical models);
it has no reader for `semantic_manifest.json`, and the integration that once read dbt's legacy
`metrics:` spec was deprecated in October 2023. This project therefore retired its MetricFlow
semantic model rather than maintain two metric definitions — Cube is the single home for metrics.

## Things that cost time here

**dbt column documentation is wiring, not documentation.** `as_dimensions()` emits only columns
declared in dbt YAML, and dimension types come from `data_type`. Skip the declaration and the
column does not exist in Cube; skip `data_type` and every dimension renders as `string`,
including dates — which removes every time dimension and, with them, all time grouping and
rolling windows. `fct_skill_readiness_monthly` was the only cube that generated correctly before
this was fixed, because its enforced contract had already forced every column and type to be
declared. The contract was added for consumer safety; making the serving layer work was a
dividend nobody planned.

**Generation runs on the host, not inside Cube.** The documented `model/globals.py` +
`template.add_variable('dbt', dbt)` pattern was tried first. The Cube image embeds a CPython
with no pip and no ensurepip, so `cube_dbt` has to be vendored onto `sys.path`; and once it
imports, handing the `Dbt` object to `add_variable` fails schema compilation with
`Error: Unable to represent PyObject in JS`. Host-side generation is better regardless — the
output is diffable in review and `--check` becomes possible.

**Composite grains need an explicit primary key.** cube_dbt infers a primary key from dbt's
`unique` + `not_null` tests, which covers every single-column key here. It cannot see a
composite grain, because that is asserted by the local `unique_combination_of_columns` macro.
Cube refuses to compile a cube that has joins and no primary key, so `fct_account_health_daily`
and `fct_skill_readiness_monthly` declare a concatenated `pk` dimension in their templates.

Related, and worth watching: that same inference means **a data-quality test changes the serving
layer**. `dim_role.role_name` carries a `unique` test to protect the name-based conformance join,
and cube_dbt reads it as part of the primary key. Harmless here — the pair is still unique — but
the coupling is real.

**Postgres integer division.** `seats_activated / seats_licensed` on two integer columns returns
`0`, not `0.85`, and Cube reports it without complaint. Every ratio measure carries `::numeric`.

**Windows path filter.** dbt writes OS-native paths into the manifest, so `filter(paths=["marts/"])`
matches nothing on Windows and yields zero cubes with no error. Use `"marts"`.

## Verifying

```bash
python cube/generate.py --check        # model/ is in sync with dbt
python cube/tests/test_parity.py       # Cube's numbers match direct SQL (6 cases)
python cube/mcp/server.py --selftest   # the agent path, without an MCP client
```

The BI path, with `psql` standing in for Tableau — same governed measures, no SQL against marts:

```bash
PGPASSWORD=cube psql -h localhost -p 15432 -U cube -d cube -c \
  "select MEASURE(seats_licensed_eom), MEASURE(seat_activation_rate),
          DATE_TRUNC('month', date_day) as mth
   from fct_account_health_daily where date_day >= '2025-10-01' group by 3 order by 3"
```

December returns **665** licensed seats and **0.851** activation. If licensed comes back near
20,615 the semi-additive handling has regressed — see `is_month_end` in
`int_account_health_base.sql`.

## Registering the MCP server

```json
{
  "mcpServers": {
    "cube": {
      "command": "python",
      "args": ["C:/path/to/dbt_edtech_ps_modeling/cube/mcp/server.py"]
    }
  }
}
```

Two tools: `list_metrics` (the governed catalogue) and `query_metrics` (measures by name, with
dimensions, granularity and filters). The agent cannot write SQL, invent an aggregation, or sum
a semi-additive seat count across days. It resolves the same measures Tableau does.
