{{
    config(materialized='table')
}}

-- Grain: one row per learner x skill x month. Periodic snapshot.
--
-- This is the model the whole project was one join short of. Pluralsight's Ready programs --
-- Cloud Ready, SecureReady, AI Academy -- are all sold on the same promise: assess workforce
-- readiness, close the measured skills gap, validate capability. The warehouse stored the
-- assessment (fct_assessment_attempt) and, once dim_role landed, the target (role_skill_map), but
-- never the gap between them. The README deferred it as "computed downstream." Downstream is here.
--
-- MATERIALIZATION: `table`, not incremental, and the reason is the interesting part. A late-
-- arriving attempt does not merely add a month -- through the carry-forward below it REWRITES
-- every subsequent month for that learner/skill. A forward watermark is not slow here, it is
-- structurally wrong. That is a sharper version of the argument fct_content_progress already
-- makes: there, a per-key watermark was enough because each key's aggregates are self-contained;
-- here a single new fact ripples forward indefinitely, so there is no correct watermark at all.

with account_bounds as (
    select
        account_id,
        min(snapshot_date) as first_day,
        max(snapshot_date) as last_day
    from {{ ref('stg_subscriptions') }}
    group by 1
),

learner_months as (
    -- Bounded to each learner's account window on purpose. metricflow_time_spine runs 2000-2030;
    -- an unbounded cross join of 18 learners x 6 skills x 361 months is a 39,000-row accident
    -- that would still look plausible in a row count.
    select
        l.learner_id,
        l.account_id,
        l.role_id,
        date_trunc('month', t.date_day)::date as month_start
    from {{ ref('dim_learner') }} l
    join account_bounds b
        on b.account_id = l.account_id
    join {{ ref('metricflow_time_spine') }} t
        on t.date_day >= b.first_day
        and t.date_day <= b.last_day
    group by 1, 2, 3, 4
),

skill_scope as (
    -- Which skills belong on a learner's row at all. The union of two different answers, because
    -- neither alone is right:
    --   * role targets only  -> loses any skill someone was actually assessed on outside their
    --                           role profile, including the project's own L2001 Incident Response
    --                           story if the role map ever missed that pairing.
    --   * attempted only     -> makes "gap" undefined; you cannot be short of a target that was
    --                           never set, and the unassessed learner disappears entirely, which
    --                           is precisely the person a CSM needs to see.
    -- is_role_target keeps the two readings distinguishable downstream.
    select
        learner_id,
        skill_id,
        bool_or(is_role_target)     as is_role_target,
        max(target_proficiency)     as target_proficiency
    from (
        select
            l.learner_id,
            rsm.skill_id,
            true as is_role_target,
            rsm.target_proficiency
        from {{ ref('dim_learner') }} l
        join {{ ref('role_skill_map') }} rsm
            on rsm.role_id = l.role_id

        union all

        select distinct
            a.learner_id,
            a.skill_id,
            false as is_role_target,
            null::int as target_proficiency
        from {{ ref('fct_assessment_attempt') }} a
    ) x
    group by 1, 2
),

monthly_attempts as (
    -- The month's score is the LATEST attempt, not the highest. The distinction is load-bearing:
    -- L2001 goes 96 -> 187 on Incident Response, and a re-attempt that scores LOWER is a real
    -- signal about the learner, not noise to be maxed away. array_agg ordered by attempt_ts desc,
    -- taking element 1, is the readable way to say "last value in the group" in Postgres.
    select
        learner_id,
        skill_id,
        date_trunc('month', attempt_ts)::date            as month_start,
        count(*)                                         as attempts_in_month,
        max(attempt_ts)                                  as last_attempt_in_month,
        (array_agg(score order by attempt_ts desc))[1]   as monthly_score
    from {{ ref('fct_assessment_attempt') }}
    group by 1, 2, 3
),

grid as (
    select
        lm.learner_id,
        lm.account_id,
        lm.role_id,
        lm.month_start,
        s.skill_id,
        s.is_role_target,
        s.target_proficiency
    from learner_months lm
    join skill_scope s
        on s.learner_id = lm.learner_id
),

joined as (
    select
        g.*,
        ma.monthly_score,
        ma.attempts_in_month,
        ma.last_attempt_in_month
    from grid g
    left join monthly_attempts ma
        on ma.learner_id = g.learner_id
        and ma.skill_id  = g.skill_id
        and ma.month_start = g.month_start
),

islands as (
    -- CARRY-FORWARD, and the reason this model is worth writing. A Skill IQ persists between
    -- assessments: if you scored 187 in September and took nothing in October, your skill IQ in
    -- October is still 187, not null. The natural expression is
    --   last_value(monthly_score) ignore nulls over (...)
    -- but Postgres has no IGNORE NULLS. The standard workaround is a running count of non-nulls
    -- as a grouping key: the count only increments on a month that HAS a score, so every month
    -- between two assessments shares the count of the assessment that opened the stretch. Each
    -- such "island" therefore contains exactly one non-null value, at its start.
    --
    -- (The alternative is a lateral as-of join -- for each row, the most recent attempt at or
    -- before this month. It reads more directly but is a correlated subquery per row; the window
    -- version is a single ordered pass and scales far better.)
    select
        *,
        count(monthly_score) over (
            partition by learner_id, skill_id order by month_start
            rows between unbounded preceding and current row
        ) as iq_island,
        sum(coalesce(attempts_in_month, 0)) over (
            partition by learner_id, skill_id order by month_start
            rows between unbounded preceding and current row
        ) as attempts_to_date,
        max(last_attempt_in_month) over (
            partition by learner_id, skill_id order by month_start
            rows between unbounded preceding and current row
        ) as latest_attempt_ts
    from joined
),

carried as (
    select
        *,
        -- One non-null per island, so max() within the island IS the last known value.
        max(monthly_score) over (
            partition by learner_id, skill_id, iq_island
        ) as current_skill_iq
    from islands
)

select
    c.month_start,
    c.learner_id,
    -- account_sk as of month end, via the project's standard date-range join (::date on both
    -- sides -- see README on why comparing a date against an 08:00 timestamp loses a day).
    a.account_sk,
    c.role_id,
    c.skill_id,
    c.is_role_target,
    c.target_proficiency,
    c.current_skill_iq,
    c.latest_attempt_ts,
    c.attempts_to_date,

    -- Signed gap: positive means short of target. Null when there is no target (a skill the
    -- learner was assessed on but their role doesn't ask for) or no score yet.
    c.target_proficiency - c.current_skill_iq as skill_gap,

    -- Three-state on purpose, and NOT collapsed to a boolean. A learner who has never been
    -- assessed is not "failing" -- they are invisible, which is a different and usually more
    -- urgent finding for a CSM. Null current_skill_iq is the finding, not a data-quality problem.
    case
        when c.current_skill_iq is null or c.target_proficiency is null then null
        else c.current_skill_iq >= c.target_proficiency
    end as is_at_target,
    c.current_skill_iq is not null as has_attempted

from carried c
left join {{ ref('int_accounts_scd2') }} a
    on a.account_id = c.account_id
    and (c.month_start + interval '1 month' - interval '1 day')::date >= a.effective_start_date::date
    and (c.month_start + interval '1 month' - interval '1 day')::date <  a.effective_end_date::date
