-- Grain: one row per learner per source change event (raw, not yet collapsed to current state)
select
    learner_id,
    acct_id            as account_id,
    role_title_cd      as role_title,
    team_desc          as team,
    learner_status_cd  as learner_status,
    source_updated_at  as source_updated_at
from {{ source('raw', 'learners') }}
