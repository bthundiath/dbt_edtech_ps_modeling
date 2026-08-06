#!/usr/bin/env python
"""An MCP server over Cube Core's REST API.

    python cube/mcp/server.py --selftest    # exercise the tools without an MCP client
    python cube/mcp/server.py               # run as an MCP stdio server

WHY THIS EXISTS
---------------
Cube ships an official MCP server, but it is a **Cube Cloud** feature on Premium and Enterprise
plans. Cube Core -- the Apache-2.0 project this repo runs -- ships SQL, REST, and GraphQL and
no MCP. Since the whole point of choosing Cube Core was to keep the stack open source, the
agent path has to be built rather than bought. It is about eighty lines, because Cube's REST
API is already doing the hard part.

THE ACTUAL POINT
----------------
Not "an agent can reach the database" -- it always could. The point is what the agent *cannot*
do. Through these two tools it can only:

  * ask which metrics exist, and
  * request them BY NAME, with dimensions and filters Cube recognises.

It cannot write SQL, cannot invent an aggregation, cannot sum a semi-additive seat count across
days, and cannot quietly use a different definition of `seat_activation_rate` than the one
Tableau gets through the SQL API. Both clients resolve the same measure in the same model. That
is the governance argument for a semantic layer, and it only holds if the agent is denied the
raw warehouse -- which is a deployment decision, not something this file can enforce on its own.
"""

import argparse
import json
import os
import pathlib
import sys
import time

import httpx
import jwt

CUBE_URL = os.environ.get("CUBE_API_URL", "http://localhost:4000/cubejs-api/v1")
ENV_FILE = pathlib.Path(__file__).resolve().parents[1] / ".env"


def _api_secret() -> str:
    """CUBEJS_API_SECRET from the environment, falling back to cube/.env."""
    if secret := os.environ.get("CUBEJS_API_SECRET"):
        return secret
    if ENV_FILE.exists():
        for line in ENV_FILE.read_text(encoding="utf-8").splitlines():
            if line.startswith("CUBEJS_API_SECRET="):
                return line.split("=", 1)[1].strip()
    sys.exit(f"CUBEJS_API_SECRET not set and not found in {ENV_FILE}")


def _headers() -> dict:
    # Cube in dev mode accepts unauthenticated requests, which makes it easy to not notice the
    # token is missing until the first non-dev deployment. Always sign one.
    token = jwt.encode({"exp": int(time.time()) + 300}, _api_secret(), algorithm="HS256")
    return {"Authorization": token, "Content-Type": "application/json"}


def _get_meta() -> dict:
    r = httpx.get(f"{CUBE_URL}/meta", headers=_headers(), timeout=30)
    r.raise_for_status()
    return r.json()


def list_metrics_impl() -> str:
    """The governed catalogue: every cube, its measures and its dimensions."""
    meta = _get_meta()
    out = []
    for c in meta.get("cubes", []):
        out.append({
            "cube": c["name"],
            "description": (c.get("description") or "").strip()[:300] or None,
            "measures": [
                {"name": m["name"], "type": m.get("type"),
                 "description": (m.get("description") or "").strip()[:300] or None}
                for m in c.get("measures", []) if m.get("isVisible", True)
            ],
            "dimensions": [
                {"name": d["name"], "type": d.get("type")}
                for d in c.get("dimensions", []) if d.get("isVisible", True)
            ],
        })
    return json.dumps(out, indent=2)


def query_metrics_impl(measures, dimensions=None, time_dimension=None,
                       granularity=None, date_range=None, filters=None, limit=500) -> str:
    """Run a Cube query. Measures and dimensions are fully-qualified `cube.name` strings."""
    query = {"measures": measures, "limit": limit}
    if dimensions:
        query["dimensions"] = dimensions
    if time_dimension:
        td = {"dimension": time_dimension}
        if granularity:
            td["granularity"] = granularity
        if date_range:
            td["dateRange"] = date_range
        query["timeDimensions"] = [td]
    if filters:
        query["filters"] = filters

    r = httpx.post(f"{CUBE_URL}/load", headers=_headers(),
                   json={"query": query}, timeout=60)
    payload = r.json()
    if "error" in payload:
        # Surfaced rather than raised: an agent asking for a measure that does not exist should
        # be told so and given the chance to call list_metrics, not handed a stack trace.
        return json.dumps({"error": payload["error"], "query_sent": query}, indent=2)
    return json.dumps(payload.get("data", []), indent=2, default=str)


def build_server():
    from mcp.server.fastmcp import FastMCP

    mcp = FastMCP("cube-semantic-layer")

    @mcp.tool()
    def list_metrics() -> str:
        """List every governed metric and dimension available in the semantic layer.

        Call this first. Measures and dimensions must be referenced by their exact
        `cube_name.field_name` in query_metrics.
        """
        return list_metrics_impl()

    @mcp.tool()
    def query_metrics(
        measures: list[str],
        dimensions: list[str] | None = None,
        time_dimension: str | None = None,
        granularity: str | None = None,
        date_range: list[str] | None = None,
        filters: list[dict] | None = None,
        limit: int = 500,
    ) -> str:
        """Query governed metrics by name. No SQL.

        measures:       e.g. ["fct_account_health_daily.seat_activation_rate"]
        dimensions:     e.g. ["dim_account.account_name"]
        time_dimension: e.g. "fct_account_health_daily.date_day"
        granularity:    day | week | month | quarter | year
        date_range:     ["2025-10-01", "2025-12-31"]
        filters:        [{"member": "dim_account.account_id", "operator": "equals",
                          "values": ["1002"]}]
        """
        return query_metrics_impl(measures, dimensions, time_dimension,
                                  granularity, date_range, filters, limit)

    return mcp


def selftest() -> int:
    print("=== list_metrics ===")
    cat = json.loads(list_metrics_impl())
    for c in cat:
        print(f"  {c['cube']:<30} measures={len(c['measures'])} dimensions={len(c['dimensions'])}")

    print("\n=== query_metrics: Beta Corp seat activation, monthly ===")
    print(query_metrics_impl(
        measures=["fct_account_health_daily.seats_licensed_eom",
                  "fct_account_health_daily.seats_activated_eom",
                  "fct_account_health_daily.seat_activation_rate"],
        time_dimension="fct_account_health_daily.date_day",
        granularity="month",
        date_range=["2025-11-01", "2025-12-31"],
        filters=[{"member": "dim_account.account_id", "operator": "equals", "values": ["1002"]}],
    ))

    print("\n=== query_metrics: SecureReady readiness at Beta Corp ===")
    print(query_metrics_impl(
        measures=["fct_skill_readiness_monthly.learners_with_target",
                  "fct_skill_readiness_monthly.learners_never_assessed",
                  "fct_skill_readiness_monthly.learners_at_target",
                  "fct_skill_readiness_monthly.pct_learners_at_target"],
        dimensions=["dim_role.role_name"],
        time_dimension="fct_skill_readiness_monthly.month_start",
        granularity="month",
        date_range=["2025-12-01", "2025-12-31"],
        filters=[{"member": "dim_role.role_name", "operator": "equals",
                  "values": ["Security Analyst"]}],
    ))

    print("\n=== query_metrics: a measure that does not exist (error handling) ===")
    print(query_metrics_impl(measures=["fct_account_health_daily.not_a_real_measure"])[:300])
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--selftest", action="store_true",
                    help="call the tools directly, without an MCP client")
    args = ap.parse_args()
    raise SystemExit(selftest() if args.selftest else build_server().run())
