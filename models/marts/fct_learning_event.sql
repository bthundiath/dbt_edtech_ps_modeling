{{
    config(
        materialized='incremental',
        unique_key='event_id',
        incremental_strategy='merge',
        on_schema_change='fail'
    )
}}

select
    event_id,
    learner_id,
    content_id,
    account_sk,
    event_type,
    event_ts,
    completion_pct,
    minutes_viewed
from {{ ref('int_learning_events_with_account') }}

{% if is_incremental() %}
where event_ts > (select max(event_ts) from {{ this }})
{% endif %}
