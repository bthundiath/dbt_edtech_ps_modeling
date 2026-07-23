-- Grain: one row per learner, current attributes only (Type 1 -- overwrite, no history kept).
-- Contrast with int_accounts_scd2: same shape of raw change-event input (a row per change),
-- but here we deliberately keep only the latest version instead of preserving every one.
--
-- L1002 is the case-study's own example made concrete: they start at account 1001, then a
-- later raw row moves them to account 1002 (contractor / M&A-style move). This model will show
-- L1002's CURRENT account as 1002. Their historical fct_learning_event rows still resolve to
-- account 1001's SCD2 version, because that fact stamps account_id straight from the raw event
-- at event time -- it never looks up dim_learner. That's what makes Type 1 safe here: the facts
-- don't depend on this dimension's current state.
with source as (
    select * from {{ ref('stg_learners') }}
),

ranked as (
    select
        *,
        row_number() over (
            partition by learner_id order by source_updated_at desc
        ) as rn
    from source
)

select
    learner_id,
    account_id,
    role_title,
    team,
    learner_status
from ranked
where rn = 1
