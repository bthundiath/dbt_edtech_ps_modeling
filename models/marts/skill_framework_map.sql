{{
    config(materialized='table')
}}

-- Grain: one row per skill per framework it maps to. A many-to-many bridge, not a flat column
-- on dim_skill, because one skill (Incident Response) legitimately maps to multiple frameworks
-- (NIST NICE, DCWF, SANS) for different reporting audiences -- a flat mapping column can't
-- represent that overlap without picking one framework and losing the others.
select
    skill_id,
    framework_name,
    framework_category
from {{ ref('stg_skill_framework_map') }}
