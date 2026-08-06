-- Grain: one row per role. Plain conformed dimension, natural key -- nothing to historize and
-- nothing to join, so no intermediate step (same call as dim_content and dim_skill).
--
-- The business reason this exists: Pluralsight sells Role IQ, not just Skill IQ. Leaders assign
-- learners and whole teams to a role and track aggregate role proficiency against it. Before this,
-- dim_learner.role_title was free text -- "Security Analyst" appeared four times at account 1002
-- as four unrelated strings, with nowhere to record what a Security Analyst is supposed to know.
select
    role_id,
    role_name,
    role_family,
    role_level
from {{ ref('stg_roles') }}
