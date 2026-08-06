-- Singular test: a carried-forward Skill IQ must stay on the 0-300 scale.
--
-- This guards the carry-forward window in fct_skill_readiness_monthly specifically, not the raw
-- scores -- assert_assessment_scores_in_range.sql already covers those at the source. The failure
-- mode here is different and subtler: if the island-grouping logic ever mis-partitions, a value
-- bleeds across learner or skill boundaries and shows up as a plausible-looking number attached to
-- the wrong person. A range check won't catch every version of that, but it catches the loud ones.
select
    learner_id,
    skill_id,
    month_start,
    current_skill_iq
from {{ ref('fct_skill_readiness_monthly') }}
where current_skill_iq is not null
  and (current_skill_iq < 0 or current_skill_iq > 300)
