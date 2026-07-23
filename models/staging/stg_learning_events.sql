-- Grain: one row per learner interaction, as it lands from the source system
select
    event_id,
    learner_id,
    content_id,
    account_id,
    event_type,
    event_ts,
    completion_pct
from {{ source('raw', 'learning_events') }}
