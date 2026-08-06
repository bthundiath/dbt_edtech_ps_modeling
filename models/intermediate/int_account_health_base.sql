-- Grain: one row per account per calendar day inside that account's subscribed window.
--
-- Exists to give fct_account_health_daily a DENSE daily grain to compute rolling windows over.
-- The mart previously full-outer-joined a usage rollup against the subscription snapshot, which
-- produces rows only on days something happened -- fine for per-day numbers, useless for a
-- trailing window, because `rows between 29 preceding` counts 30 ROWS, and 30 rows only means 30
-- calendar days if every calendar day is present. Densifying here is what makes the window in the
-- mart mean what its column name says.
--
-- Two other things this fixes for free: the old full outer join could emit a row with a NULL
-- account_sk (a usage row whose event fell outside every SCD2 window); the spine version cannot,
-- because account_sk is resolved from the spine rather than coalesced from either side. And every
-- emitted day now has subscription coverage by construction.
with bounds as (
    select
        account_id,
        min(snapshot_date) as first_day,
        max(snapshot_date) as last_day
    from {{ ref('stg_subscriptions') }}
    group by 1
),

spine as (
    -- Bounded per account on purpose. date_spine runs 2000-01-01 to 2030-01-01
    -- (~11,000 rows); cross-joining it against accounts unbounded is a row-count accident.
    select
        b.account_id,
        t.date_day
    from bounds b
    join {{ ref('date_spine') }} t
        on t.date_day >= b.first_day
        and t.date_day <= b.last_day
),

spine_versioned as (
    -- The project's standard date-range join to the SCD2 dimension, with ::date on the timestamp
    -- side (see README: comparing a calendar date against an 08:00 effective-start timestamp
    -- silently excludes that version's first day).
    select
        s.account_id,
        s.date_day,
        a.account_sk
    from spine s
    left join {{ ref('int_accounts_scd2') }} a
        on s.account_id = a.account_id
        and s.date_day >= a.effective_start_date::date
        and s.date_day <  a.effective_end_date::date
),

events as (
    -- Back to account_id: every rolling window below must partition on the durable business key,
    -- not on account_sk, so the account_id has to travel with the events.
    select
        a.account_id,
        e.learner_id,
        e.event_type,
        e.minutes_viewed,
        e.event_ts::date as activity_date
    from {{ ref('fct_learning_event') }} e
    join {{ ref('int_accounts_scd2') }} a
        on e.account_sk = a.account_sk
),

daily_usage as (
    select
        account_id,
        activity_date,
        count(*)                                          as events_ct,
        count(*) filter (where event_type = 'completion') as completions,
        count(distinct learner_id)                        as active_learners,
        sum(minutes_viewed)                               as minutes_viewed
    from events
    group by 1, 2
),

learner_days as (
    select distinct account_id, learner_id, activity_date from events
),

active_7d as (
    -- count(distinct ...) is NOT a window aggregate in Postgres, so active_learners_7d cannot be
    -- written as `count(distinct learner_id) over (rows between 6 preceding and current row)` --
    -- it is a syntax error, not a slow query. A range self-join over the learner-day grain is the
    -- correct alternative and stays readable at this volume. (The clever version --
    -- gaps-and-islands: flag a learner-day as "new to the window" when their previous activity
    -- was more than 6 days back, then sum() over -- scales better and reads far worse.)
    --
    -- This is also why the distinct count lives here rather than in the mart alongside the
    -- additive rolling sums: it is a join, not a window, and joins belong in intermediate.
    select
        s.account_id,
        s.date_day,
        count(distinct ld.learner_id) as active_learners_7d
    from spine_versioned s
    left join learner_days ld
        on ld.account_id = s.account_id
        and ld.activity_date between s.date_day - 6 and s.date_day
    group by 1, 2
)

select
    sv.account_sk,
    sv.account_id,
    sv.date_day,
    coalesce(du.events_ct, 0)       as events_ct,
    coalesce(du.completions, 0)     as completions,
    coalesce(du.active_learners, 0) as active_learners,
    coalesce(du.minutes_viewed, 0)  as minutes_viewed,
    a7.active_learners_7d,
    sub.seats_activated,
    sub.seats_licensed,
    sub.days_to_renewal,

    -- SEMI-ADDITIVITY, made explicit. seats_licensed and seats_activated are balances: they
    -- add up across accounts but never across days. MetricFlow could declare that
    -- (non_additive_dimension), and a serving layer that cannot -- Cube has no equivalent --
    -- needs the closing-balance day marked in the data instead. A filtered sum over one row
    -- per account per month IS additive, so `sum(seats_licensed) where is_month_end` is
    -- correct at month grain where a plain sum is 31x wrong.
    --
    -- Computed here in the base view rather than in the mart on purpose: the mart reads
    -- through a 58-day incremental lookback, and a partial month in that window would make
    -- max(date_day) pick a mid-month day. This view always sees the full history.
    sv.date_day = max(sv.date_day) over (
        partition by sv.account_id, date_trunc('month', sv.date_day)
    ) as is_month_end
from spine_versioned sv
left join daily_usage du
    on du.account_id = sv.account_id
    and du.activity_date = sv.date_day
left join active_7d a7
    on a7.account_id = sv.account_id
    and a7.date_day = sv.date_day
left join {{ ref('fct_subscription_snapshot') }} sub
    on sub.account_sk = sv.account_sk
    and sub.date_day = sv.date_day
