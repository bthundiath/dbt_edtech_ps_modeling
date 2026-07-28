{{
    config(
        materialized='incremental',
        unique_key=['learner_id', 'content_id'],
        incremental_strategy='merge',
        on_schema_change='fail'
    )
}}

-- Grain: one row per learner x content. Accumulating snapshot: started_at, last_activity_at,
-- and completed_at get overwritten in place as the learner progresses, rather than a new row
-- being appended per event (that's fct_learning_event's job). The defining trick of an
-- accumulating snapshot done incrementally: find which (learner_id, content_id) keys have
-- *any* new activity since the last run, then recompute each one's aggregates over its FULL
-- event history (not just the new events) -- otherwise started_at could get overwritten with
-- a later date than the learner's true first touch. `merge` then updates the existing row for
-- keys that already exist and inserts fresh ones for keys seen for the first time.
--
-- changed_keys compares each event against that SAME key's own stored last_activity_at (a
-- self-join against {{ this }}), not a single global watermark across the whole table. A global
-- "event_ts > max(last_activity_at) across every row" watermark silently drops late-arriving
-- events for any key that isn't the most-recently-active one in the whole fact -- e.g. a
-- backfilled or corrected event for a learner/content pair that's been quiet for months, while
-- other pairs have already advanced past that date. Comparing per-key is what makes an
-- accumulating snapshot actually accumulate correctly regardless of arrival order.

with events as (
    select * from {{ ref('int_learning_events_with_account') }}
),

changed_keys as (
    select distinct e.learner_id, e.content_id
    from events e
    {% if is_incremental() %}
    left join {{ this }} t
        on e.learner_id = t.learner_id
        and e.content_id = t.content_id
    where t.learner_id is null
       or e.event_ts > t.last_activity_at
    {% endif %}
),

relevant_events as (
    -- every event ever recorded for a key touched this run, not just the new ones
    select e.*
    from events e
    inner join changed_keys ck
        on e.learner_id = ck.learner_id
        and e.content_id = ck.content_id
),

first_touch as (
    select distinct on (learner_id, content_id)
        learner_id,
        content_id,
        account_sk
    from relevant_events
    order by learner_id, content_id, event_ts asc
)

select
    f.account_sk,
    r.learner_id,
    r.content_id,
    min(r.event_ts) as started_at,
    max(r.event_ts) as last_activity_at,
    min(case when r.event_type = 'completion' then r.event_ts end) as completed_at
from relevant_events r
join first_touch f
    on r.learner_id = f.learner_id
    and r.content_id = f.content_id
group by f.account_sk, r.learner_id, r.content_id
