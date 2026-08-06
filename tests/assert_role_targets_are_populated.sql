-- Singular test: a row flagged as a role target must actually carry a target.
--
-- fct_skill_readiness_monthly builds its grain from a union of two sources -- skills a role
-- requires, and skills a learner was assessed on. is_role_target distinguishes them, and
-- target_proficiency is legitimately null on the second kind. But a TRUE is_role_target with a
-- null target means the union collapsed wrong (bool_or picked up the role branch while max()
-- lost its value), and every downstream skill_gap for that role silently becomes null -- a
-- readiness report that quietly reports nothing rather than reporting a problem.
select
    learner_id,
    skill_id,
    month_start,
    is_role_target,
    target_proficiency
from {{ ref('fct_skill_readiness_monthly') }}
where is_role_target
  and target_proficiency is null
