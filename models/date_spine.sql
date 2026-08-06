{{ config(materialized='table') }}

-- A dense calendar, used to densify grains: int_account_health_base joins it to give every
-- account a row per day (which is what makes `rows between 29 preceding` mean 30 calendar
-- days), and fct_skill_readiness_monthly uses it to build the learner x skill x month grid.
--
-- Originally `metricflow_time_spine`, and it existed only because MetricFlow refused to parse
-- any semantic model without one. MetricFlow has since been retired in favour of Cube (see
-- docs/semantic-context-layer.md), but by then two models had come to depend on this as a real
-- date spine -- so it outlived the requirement that created it and got a name that describes
-- what it does.
--
-- Not a dim_date: no fiscal calendar, no day-of-week, no role-playing. That gap is still open
-- and is listed in docs/pluralsight-fidelity-review.md.
select
    cast(d as date) as date_day
from generate_series(
    '2000-01-01'::date,
    '2030-01-01'::date,
    interval '1 day'
) as t(d)
