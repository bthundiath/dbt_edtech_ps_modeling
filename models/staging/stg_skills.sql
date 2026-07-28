-- Grain: one row per skill. Purely descriptive and stable, same shape as stg_content -- no
-- intermediate step needed for this one either.
select
    skill_id,
    skill_name_desc as skill_name,
    skill_area_desc as skill_area
from {{ source('raw', 'skills') }}
