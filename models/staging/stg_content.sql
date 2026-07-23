-- Grain: one row per content item. Purely descriptive, already stable in the raw system -- no
-- versions to collapse (unlike learners) and no dates to resolve (unlike accounts), so this
-- one flows straight through to the mart with no intermediate step at all.
select
    content_id,
    content_name,
    content_type_cd    as content_type,
    product_line_cd    as product_line,
    skill_area_desc    as skill_area
from {{ source('raw', 'content') }}
