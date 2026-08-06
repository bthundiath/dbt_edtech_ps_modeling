-- Grain: one row per role x skill. Many-to-many both ways -- a role needs several skills, and a
-- skill (Cloud Architecture, say) is targeted by several roles at different levels.
select
    role_id,
    skill_id,
    target_proficiency_val as target_proficiency,
    is_core_skill_flag     as is_core_skill
from {{ source('raw', 'role_skill_map') }}
