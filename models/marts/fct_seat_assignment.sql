{{
    config(materialized='table')
}}

-- Grain: one row per seat assignment. Accumulating snapshot -- milestones fill in on the SAME row
-- as the seat progresses through its life, rather than a new row being appended per milestone.
--
-- WHY THIS EXISTS: it is the front half of the renewal conversation. Before this, the
-- licensed -> assigned -> activated -> engaged funnel existed only as aggregate counts on
-- fct_subscription_snapshot, so "which paid seats were never touched" -- the first question any
-- CSM asks 90 days out from a renewal -- had no join path. Now it is a where clause.
--
-- MATERIALIZATION: plain `table`, and that is a deliberate contrast, not a shortcut.
-- fct_content_progress is the same accumulating-snapshot pattern built incrementally with a
-- per-key watermark, because it grows with every learning event. Seat assignments grow with
-- headcount -- thousands of rows where events are billions. Same pattern, opposite volume, so
-- opposite call. Materialization tracks data volume, not fact-table shape; the project already
-- makes this argument for fct_assessment_attempt vs. fct_learning_event and it holds here too.
--
-- RECONCILIATION WARNING, because someone will ask. Counting active assignments as of a date will
-- NOT tie to fct_subscription_snapshot.seats_activated. That column is a synthetic linear ramp
-- toward hundreds of seats (Beta Corp is licensed for 500); this fact carries 21 real, named
-- assignments. They are different scopes and must not appear in the same query. Making them tie
-- means regenerating seats_activated_ct as the running count of assignments and letting this fact
-- become the source of truth -- correct, and a 1,356-row seed regeneration that moves every number
-- in fct_account_health_daily and every semantic-layer metric. Deferred, deliberately, and written
-- down here rather than discovered later.

with assignments as (
    select * from {{ ref('int_seat_assignments_with_account') }}
),

-- The later milestones are DERIVED, not copied from the source. That is what makes this an
-- accumulating snapshot rather than a renamed seed: assigned_at and first_login_at come from the
-- provisioning system, but first content and first completion are facts about behaviour that only
-- the event stream knows. Bounded by the seat's own window so a reassigned learner's activity
-- lands on the seat that was actually open at the time -- L1002 has three events under their
-- account-1001 seat and none under the account-1002 one, and the bound is what keeps them apart.
content_milestones as (
    select
        a.seat_assignment_id,
        min(e.event_ts)                                                as first_content_at,
        min(e.event_ts) filter (where e.event_type = 'completion')     as first_completion_at,
        count(*)                                                       as events_ct,
        sum(e.minutes_viewed)                                          as minutes_viewed
    from assignments a
    join {{ ref('fct_learning_event') }} e
        on e.learner_id = a.learner_id
        and e.event_ts >= a.assigned_at
        and (a.deactivated_at is null or e.event_ts < a.deactivated_at)
    group by 1
)

select
    a.seat_assignment_id,
    a.account_sk,
    a.contract_id,
    a.learner_id,
    a.seat_type,

    -- milestones, in order
    a.assigned_at,
    a.first_login_at,
    cm.first_content_at,
    cm.first_completion_at,
    a.deactivated_at,

    -- lag measures. These are the reason an accumulating snapshot is worth building at all: the
    -- durations between milestones are the measures, and they only exist once the milestones sit
    -- on one row. fct_content_progress notably never computed its own (days_to_complete), which
    -- is a gap worth naming rather than repeating.
    a.first_login_at - a.assigned_at                     as days_to_first_login,
    cm.first_content_at::date - a.first_login_at         as days_login_to_first_content,
    cm.first_completion_at::date - a.assigned_at         as days_to_first_completion,

    coalesce(cm.events_ct, 0)      as events_ct,
    coalesce(cm.minutes_viewed, 0) as minutes_viewed,

    -- The funnel, as flags. Note the deliberate asymmetry: `is_activated` is about the seat ever
    -- having been used, so a since-deactivated seat that was used still counts as activated. A
    -- seat that is assigned, unused, and still being paid for is the one that should show up.
    a.first_login_at    is not null as is_activated,
    cm.first_content_at is not null as is_engaged,
    a.deactivated_at    is null     as is_active_seat,
    (a.first_login_at is null and a.deactivated_at is null) as is_never_used

from assignments a
left join content_milestones cm
    on cm.seat_assignment_id = a.seat_assignment_id
