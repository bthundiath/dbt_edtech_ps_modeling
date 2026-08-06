{{
    config(
        materialized='incremental',
        unique_key=['learner_id', 'date_day'],
        incremental_strategy='merge',
        on_schema_change='fail'
    )
}}

-- on_schema_change='fail' is deliberate and was added the hard way. This model did not set it,
-- so it inherited dbt's default of 'ignore' -- and with incremental_strategy='merge', dbt builds
-- the DML column list from the TARGET relation. Adding minutes_viewed upstream would therefore
-- have been SILENTLY DROPPED here: no error, no warning, no column, a model that looks healthy
-- and reports no minutes. Its parent fct_learning_event fails loudly on the same change. That
-- contrast -- one model screams, its child lies -- is the argument for setting this explicitly on
-- every incremental model rather than only where you remembered to.

-- Grain: learner x day. Periodic snapshot: a new row appears every day a learner is active,
-- rather than existing rows being revised in place -- the distinction that matters against
-- fct_content_progress's accumulating-snapshot pattern next to it. Same rollup idiom as
-- fct_account_health_daily, one grain lower (learner instead of account), so trend dashboards
-- aggregate off this instead of scanning fct_learning_event's raw rows.
select
    account_sk,
    learner_id,
    date_trunc('day', event_ts) as date_day,
    count(*) as events_ct,
    count(*) filter (where event_type = 'completion') as completions_ct,
    count(*) filter (where event_type = 'start') as starts_ct,
    count(distinct content_id) as distinct_content_touched,
    sum(minutes_viewed) as minutes_viewed
from {{ ref('int_learning_events_with_account') }}

{% if is_incremental() %}
where event_ts > (select coalesce(max(date_day), '1900-01-01'::timestamp) from {{ this }})
{% endif %}

group by 1, 2, 3
