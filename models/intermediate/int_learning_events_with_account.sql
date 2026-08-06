-- Grain: one row per learning event, now carrying the correct account_sk for its own event date
select
    e.event_id,
    e.learner_id,
    e.content_id,
    e.event_type,
    e.event_ts,
    e.completion_pct,
    e.minutes_viewed,
    a.account_sk
from {{ ref('stg_learning_events') }} e
left join {{ ref('int_accounts_scd2') }} a
    on e.account_id = a.account_id
    and e.event_ts >= a.effective_start_date
    and e.event_ts < a.effective_end_date
