{{ config(materialized='table') }}

-- Required by the dbt Semantic Layer / MetricFlow for any metric with a time dimension.
-- Not in the original worked example (this requirement was added in a later dbt version),
-- but semantic_models/account_health.yml won't parse without one.
select
    cast(d as date) as date_day
from generate_series(
    '2000-01-01'::date,
    '2030-01-01'::date,
    interval '1 day'
) as t(d)
