{{
    config(materialized='table')
}}

select
    learner_id,
    account_id,
    role_title,   -- the source system's free-text label, kept for traceability
    role_id,      -- the conformed FK to dim_role, resolved once in int_learners_type1
    team,
    learner_status
from {{ ref('int_learners_type1') }}
