-- Grain: one row per learner interaction, as it lands from the source system
select
    event_id,
    learner_id,
    content_id,
    account_id,
    event_type,
    event_ts,
    completion_pct,
    -- Minutes viewed IN THIS EVENT, not cumulative-to-date on the content. Everything downstream
    -- sums it, so a running total would triple-count a start -> progress -> completion sequence.
    -- `start` rows carry 0 rather than null, so the not_null test on the column means something.
    -- This is Pluralsight's consumption currency: the engagement number leaders see, the signal
    -- that decides what content gets produced, and the allocation basis for the author royalty
    -- pool (each author is paid their share of total platform minutes).
    minutes_viewed_ct as minutes_viewed
from {{ source('raw', 'learning_events') }}
