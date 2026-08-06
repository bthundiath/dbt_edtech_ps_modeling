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
    r.learner_id,
    r.account_id,
    r.role_title,
    -- Conform the free-text job title to a role_id by joining stg_roles on the name. This is the
    -- same idiom int_assessment_attempts_with_account already uses to turn a raw skill_name string
    -- into skill_id: the source system only ever gives you descriptive text, so you conform it
    -- ONCE, upstream, rather than at every point of use.
    --
    -- Deliberately NOT done by adding a role_id column to the learners seed. The raw source really
    -- does hand over a string, and pretending otherwise would hide the conformance step that is
    -- the interesting part. role_title stays alongside role_id for exactly that reason -- the
    -- source label and the conformed key sitting together is the denormalized-attribute-vs-FK
    -- contrast the project already tells well with dim_content.skill_area.
    ro.role_id,
    r.team,
    r.learner_status
from ranked r
left join {{ ref('stg_roles') }} ro
    on r.role_title = ro.role_name
where r.rn = 1
