{{
    config(
        materialized='incremental',
        unique_key=['account_sk', 'date_day'],
        incremental_strategy='merge',
        on_schema_change='fail'
    )
}}

-- Grain: one row per account per day (periodic snapshot), now over a DENSE daily spine.
--
-- What changed and why it mattered: active_learners_7d and completions_30d used to be plain
-- per-day aggregates -- `group by account_sk, date_trunc('day', event_ts)` with no window
-- anywhere. The column names asserted a 7- and 30-day trailing figure the SQL never computed.
-- That is the worst kind of defect: invisible to every test, obvious to anyone who reads it, and
-- confidently wrong in a dashboard. They are now real trailing windows.

with base as (
    select * from {{ ref('int_account_health_base') }}

    {% if is_incremental() %}
    -- LOOKBACK, because a rolling window and a forward-only watermark contradict each other.
    -- The old filter was `date_day > max(date_day)`, which cannot produce a correct 30-day
    -- trailing value: the first 29 new days need history the filter just excluded. It also
    -- permanently locked out late-arriving events -- once a day was built, nothing could correct
    -- it -- while saving no work at all, since the upstream aggregation recomputes in full
    -- regardless.
    --
    -- So: read 58 days back, emit from 29 days back. Every row we intend to emit then has its
    -- full 30-day window of input available, and merge on (account_sk, date_day) rewrites those
    -- recomputed rows in place. Late-arriving events inside the trailing month now correct the
    -- days they belong to instead of being ignored forever.
    where date_day >= (
        select coalesce(max(date_day), '1900-01-01'::date) from {{ this }}
    ) - interval '58 days'
    {% endif %}
),

windowed as (
    select
        *,
        -- PARTITION BY account_id, NOT account_sk. Account 1001 splits into two account_sk values
        -- at its 2025-04-15 tier change. Partitioning a trailing window by the surrogate key
        -- restarts it at every SCD2 boundary, so a 30-day count silently drops to 1 the day an
        -- account upgrades -- a plausible-looking number that is simply wrong. Rolling windows
        -- follow the durable business key; account_sk rides along on the row for the join.
        --
        -- `rows between 29 preceding` equals 30 calendar days only because int_account_health_base
        -- densifies the grain. Without the spine this would need `range between interval
        -- '29 days' preceding`, which is fragile on a date-typed order column in Postgres.
        sum(completions)    over w30 as completions_30d,
        sum(minutes_viewed) over w7  as minutes_viewed_7d,
        sum(minutes_viewed) over w30 as minutes_viewed_30d
    from base
    window
        w7  as (partition by account_id order by date_day rows between  6 preceding and current row),
        w30 as (partition by account_id order by date_day rows between 29 preceding and current row)
)

select
    account_sk,
    date_day,

    -- per-day
    active_learners,
    completions,
    minutes_viewed,

    -- trailing windows
    active_learners_7d,
    completions_30d,
    minutes_viewed_7d,
    minutes_viewed_30d,

    -- subscription state
    seats_activated,
    seats_licensed,
    days_to_renewal,

    -- Marks each account's closing snapshot within its month. Carries the semi-additive
    -- semantics that used to live in the semantic layer as a declarative property; see
    -- int_account_health_base for why it moved into the data.
    is_month_end,

    -- The health score the 'v2' literal had been promising for two commits without ever computing.
    -- Weights are a business judgement, not a fact, which is exactly why the components above are
    -- stored as raw columns: the score can be re-weighted or replaced without a backfill, and
    -- health_score_version makes a change to the formula auditable rather than a mystery shift in
    -- a trend line. least(1.0, ...) caps each component so one runaway ratio can't carry the score.
    round((
          0.40 * least(1.0, coalesce(seats_activated::numeric    / nullif(seats_licensed, 0),  0))
        + 0.40 * least(1.0, coalesce(active_learners_7d::numeric / nullif(seats_activated, 0), 0))
        + 0.20 * least(1.0, coalesce(completions_30d::numeric    / nullif(seats_activated, 0), 0))
    ) * 100, 1) as health_score,
    'v3' as health_score_version

from windowed

{% if is_incremental() %}
where date_day >= (
    select coalesce(max(date_day), '1900-01-01'::date) from {{ this }}
) - interval '29 days'
{% endif %}
