{{
    config(materialized='table')
}}

-- Grain: one row per skill. Plain conformed dim, same shape as dim_content/dim_campaign --
-- nothing to historize, nothing to join. The many-to-many mapping to reporting frameworks
-- (a skill can map to several at once) lives in skill_framework_map instead of a column here,
-- since a flat column can't represent that overlap.
select
    skill_id,
    skill_name,
    skill_area
from {{ ref('stg_skills') }}
