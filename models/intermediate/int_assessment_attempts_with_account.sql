-- Grain: one row per assessment attempt, now carrying the account version that was current
-- on the attempt date. Same date-range resolution as int_learning_events_with_account and
-- int_subscriptions_with_account -- the third and last time this join needs writing, because
-- it lives here once, not once per downstream fact.
select
    a.attempt_id,
    a.learner_id,
    a.skill_name,
    a.attempt_ts,
    a.score,
    acc.account_sk
from {{ ref('stg_assessment_attempts') }} a
left join {{ ref('int_accounts_scd2') }} acc
    on a.account_id = acc.account_id
    and a.attempt_ts >= acc.effective_start_date
    and a.attempt_ts < acc.effective_end_date
