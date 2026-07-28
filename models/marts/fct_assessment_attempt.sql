{{
    config(materialized='table')
}}

-- Grain: one row per assessment attempt. A plain table, not incremental -- assessment volume
-- is low next to learning events, so there's no append-heavy workload to justify the extra
-- merge machinery. Materialization is a volume/workload decision as much as a modeling one;
-- fct_learning_event earns incremental+merge, this one doesn't need it.
--
-- skill_id is a real FK to dim_skill (resolved from the raw skill name upstream in
-- int_assessment_attempts_with_account) rather than a denormalized skill_name -- that's what
-- lets a single attempt roll up through the skill_framework_map bridge to any reporting
-- framework. Any skill-readiness-delta metric (latest score minus first score per learner per
-- skill) is a downstream calculation on top of this fact, not a stored column -- this grain has
-- to support any number of attempts on a whole different one.
select
    attempt_id,
    learner_id,
    skill_id,
    account_sk,
    attempt_ts,
    score
from {{ ref('int_assessment_attempts_with_account') }}
