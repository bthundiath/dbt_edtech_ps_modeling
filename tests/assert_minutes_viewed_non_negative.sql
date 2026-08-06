-- Singular test: minutes viewed can never be negative, and a completion event that recorded
-- zero minutes is a source defect worth catching rather than a legitimate zero. `start` events
-- are exempt -- 0 is their correct value, since a start records intent, not consumption.
--
-- Written as a singular test rather than a generic one because dbt_utils (and its
-- accepted_range / expression_is_true tests) is not installed here; see README.
select
    event_id,
    event_type,
    minutes_viewed
from {{ ref('fct_learning_event') }}
where minutes_viewed < 0
   or (event_type in ('progress', 'completion') and minutes_viewed = 0)
