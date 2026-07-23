{{
    config(
        materialized='incremental',
        unique_key=['account_sk', 'date_day'],
        incremental_strategy='merge'
    )
}}

with usage as (
    select
        account_sk,
        date_trunc('day', event_ts) as date_day,
        count(distinct learner_id) as active_learners_7d,
        count(*) filter (where event_type = 'completion') as completions_30d
    from {{ ref('fct_learning_event') }}
    group by 1, 2
),

subscription as (
    select
        account_sk,
        date_day,
        seats_activated,
        seats_licensed,
        days_to_renewal
    from {{ ref('fct_subscription_snapshot') }}
)

select
    coalesce(u.account_sk, s.account_sk) as account_sk,
    coalesce(u.date_day, s.date_day) as date_day,
    u.active_learners_7d,
    u.completions_30d,
    s.seats_activated,
    s.seats_licensed,
    s.days_to_renewal,
    -- health_score computed downstream in the semantic layer, not hardcoded here
    'v2' as health_score_version
from usage u
full outer join subscription s
    on u.account_sk = s.account_sk and u.date_day = s.date_day

{% if is_incremental() %}
where coalesce(u.date_day, s.date_day) > (select max(date_day) from {{ this }})
{% endif %}
