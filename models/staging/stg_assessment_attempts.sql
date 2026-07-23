-- Grain: one row per assessment attempt, as it lands from the source system.
-- Deliberately single-grain -- no pre/post pairing here. A learner can have any number of
-- attempts on the same skill; anything derived from comparing attempts (a delta) is a
-- downstream calculation, not something this table's grain has to encode.
select
    attempt_id,
    learner_id,
    skill_name_desc    as skill_name,
    acct_id            as account_id,
    attempt_ts,
    score_val          as score
from {{ source('raw', 'assessment_attempts') }}
