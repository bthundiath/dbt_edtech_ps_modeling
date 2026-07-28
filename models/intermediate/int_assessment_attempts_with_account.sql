-- Grain: one row per assessment attempt, now carrying the account version that was current
-- on the attempt date, plus the conformed skill_id. Same date-range resolution as
-- int_learning_events_with_account and int_subscriptions_with_account. The skill join is the
-- same idea applied to a different dimension: the raw source only exports a skill name, so it
-- gets resolved to dim_skill's natural key here, once, instead of every downstream consumer
-- matching on free text.
select
    a.attempt_id,
    a.learner_id,
    sk.skill_id,
    a.attempt_ts,
    a.score,
    acc.account_sk
from {{ ref('stg_assessment_attempts') }} a
left join {{ ref('stg_skills') }} sk
    on a.skill_name = sk.skill_name
left join {{ ref('int_accounts_scd2') }} acc
    on a.account_id = acc.account_id
    and a.attempt_ts >= acc.effective_start_date
    and a.attempt_ts < acc.effective_end_date
