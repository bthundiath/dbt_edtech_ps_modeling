-- Grain: one row per skill per framework it maps to (many-to-many -- e.g. Incident Response
-- maps to NIST NICE, DCWF, and SANS Critical Skills simultaneously).
select
    skill_id,
    framework_name_cd as framework_name,
    framework_category_desc as framework_category
from {{ source('raw', 'skill_framework_map') }}
