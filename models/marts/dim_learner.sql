{{
    config(materialized='table')
}}

select
    learner_id,
    account_id,
    role_title,
    team,
    learner_status
from {{ ref('int_learners_type1') }}
