{{
    config(
        materialized='incremental',
        unique_key=['learner_id', 'date_day'],
        incremental_strategy='merge'
    )
}}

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
    count(distinct content_id) as distinct_content_touched
from {{ ref('int_learning_events_with_account') }}

{% if is_incremental() %}
where event_ts > (select coalesce(max(date_day), '1900-01-01'::timestamp) from {{ this }})
{% endif %}

group by 1, 2, 3
