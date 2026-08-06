#!/usr/bin/env python
"""Parity: does Cube return what the warehouse actually contains?

    python cube/tests/test_parity.py

This is the drift guard docs/semantic-context-layer.md calls for, adapted to what the stack
became. The original proposal was to diff `dbt sl query` against Cube nightly, catching two
metric definitions drifting apart. There is only one metric definition now -- MetricFlow was
retired precisely so there would be -- so that comparison no longer exists to make.

What can still drift is subtler and more likely: Cube's model going stale or wrong against the
tables underneath it. A dbt column renamed without regenerating, a measure filter that quietly
stops matching, a join that starts fanning out. Each case leaves Cube answering confidently and
incorrectly, and no dbt test would notice, because from dbt's side nothing is broken.

So each case below computes a number twice -- once through Cube's REST API, once as plain SQL
against the marts -- and asserts they agree. `python cube/generate.py --check` covers the other
half by proving the committed model still matches dbt's manifest.
"""

import io
import json
import pathlib
import sys

import httpx
import psycopg2
import yaml

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "mcp"))
from server import _headers, CUBE_URL  # noqa: E402

PROFILE = pathlib.Path.home() / ".dbt" / "profiles.yml"

# (name, cube query, equivalent SQL, tolerance)
CASES = [
    (
        "minutes_viewed, Oct 2025",
        {"measures": ["fct_account_health_daily.minutes_viewed"],
         "timeDimensions": [{"dimension": "fct_account_health_daily.date_day",
                             "dateRange": ["2025-10-01", "2025-10-31"]}]},
        """select sum(minutes_viewed) from analytics.fct_account_health_daily
           where date_day between '2025-10-01' and '2025-10-31'""",
        0.01,
    ),
    (
        "seats_licensed_eom, Dec 2025 (the semi-additive case)",
        {"measures": ["fct_account_health_daily.seats_licensed_eom"],
         "timeDimensions": [{"dimension": "fct_account_health_daily.date_day",
                             "dateRange": ["2025-12-01", "2025-12-31"]}]},
        """select sum(seats_licensed) from analytics.fct_account_health_daily
           where date_day between '2025-12-01' and '2025-12-31' and is_month_end""",
        0.01,
    ),
    (
        "seat_activation_rate, Dec 2025",
        {"measures": ["fct_account_health_daily.seat_activation_rate"],
         "timeDimensions": [{"dimension": "fct_account_health_daily.date_day",
                             "dateRange": ["2025-12-01", "2025-12-31"]}]},
        """select sum(seats_activated)::numeric / nullif(sum(seats_licensed), 0)
           from analytics.fct_account_health_daily
           where date_day between '2025-12-01' and '2025-12-31' and is_month_end""",
        0.0001,
    ),
    (
        "active_learners, Q4 2025 (distinct over the raw event grain)",
        {"measures": ["fct_learning_event.active_learners"],
         "timeDimensions": [{"dimension": "fct_learning_event.event_ts",
                             "dateRange": ["2025-10-01", "2025-12-31"]}]},
        """select count(distinct learner_id) from analytics.fct_learning_event
           where event_ts >= '2025-10-01' and event_ts < '2026-01-01'""",
        0.01,
    ),
    (
        "pct_targets_met, Dec 2025",
        {"measures": ["fct_skill_readiness_monthly.pct_targets_met"],
         "timeDimensions": [{"dimension": "fct_skill_readiness_monthly.month_start",
                             "dateRange": ["2025-12-01", "2025-12-31"]}]},
        """select count(*) filter (where is_at_target)::numeric
                  / nullif(count(*) filter (where is_role_target), 0)
           from analytics.fct_skill_readiness_monthly where month_start = '2025-12-01'""",
        0.0001,
    ),
    (
        "seats_never_used (the renewal-risk count)",
        {"measures": ["fct_seat_assignment.seats_never_used"]},
        "select count(*) from analytics.fct_seat_assignment where is_never_used",
        0.01,
    ),
]


def pg_conn():
    o = yaml.safe_load(io.open(PROFILE, encoding="utf-8"))["dbt_edtech_ps_modeling"]["outputs"]["dev"]
    return psycopg2.connect(host=o["host"], port=o.get("port", 5432), dbname=o["dbname"],
                            user=o["user"], password=o.get("pass") or o.get("password"))


def cube_value(query: dict):
    r = httpx.post(f"{CUBE_URL}/load", headers=_headers(), json={"query": query}, timeout=60)
    payload = r.json()
    if "error" in payload:
        raise RuntimeError(payload["error"])
    rows = payload.get("data", [])
    if not rows:
        return None
    return float(next(iter(rows[0].values())))


def main() -> int:
    conn = pg_conn()
    failures = 0
    print(f"{'case':<52} {'cube':>16} {'sql':>16}   result")
    print("-" * 96)
    for name, query, sql, tol in CASES:
        try:
            got = cube_value(query)
            with conn.cursor() as cur:
                cur.execute(sql)
                want = cur.fetchone()[0]
            want = float(want) if want is not None else None
            ok = (got is None and want is None) or (
                got is not None and want is not None and abs(got - want) <= tol
            )
            print(f"{name:<52} {got!s:>16} {want!s:>16}   {'OK' if ok else 'MISMATCH'}")
            if not ok:
                failures += 1
        except Exception as exc:  # noqa: BLE001
            print(f"{name:<52} {'-':>16} {'-':>16}   ERROR {exc}")
            failures += 1
    conn.close()
    print("-" * 96)
    print(f"{len(CASES) - failures}/{len(CASES)} matched")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
