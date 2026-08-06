-- Grain: one row per role. Stable catalogue -- roles get added, but a role doesn't change shape
-- the way an account's tier does, so there's no history to keep here.
select
    role_id,
    role_name_desc   as role_name,
    role_family_desc as role_family,
    role_level_cd    as role_level
from {{ source('raw', 'roles') }}
