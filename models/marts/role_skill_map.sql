-- Grain: one row per role x skill. A many-to-many bridge, and the project's first WEIGHTED one.
--
-- That weight is the difference that matters. skill_framework_map is a genuine bridge too, but it
-- is unweighted: it can only answer "is this skill part of NIST NICE." target_proficiency carries
-- a number on the SAME 0-300 Skill IQ scale as fct_assessment_attempt.score, which is what turns
-- "related to" into arithmetic -- a gap is a subtraction, and it only works because both sides
-- were deliberately put on one scale. Had targets been modelled on a 1-5 proficiency scale (the
-- obvious, wrong choice), fct_skill_readiness_monthly would be uncomputable.
--
-- is_core_skill is the second reason a bridge beats a column: a skill is core to one role and
-- merely useful to another, so the attribute belongs to the RELATIONSHIP, not to either dimension.
-- Cloud Architecture is core to a Cloud Architect at target 220 and peripheral to a QA Engineer at
-- 120; there is no single column on dim_skill that could hold both.
select
    role_id,
    skill_id,
    target_proficiency,
    is_core_skill
from {{ ref('stg_role_skill_map') }}
