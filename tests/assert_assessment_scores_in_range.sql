-- Singular test (distinct from the generic tests used everywhere else): a plain .sql file
-- under tests/ that should return zero rows. dbt fails the test if this returns anything.
-- Skill IQ is a 0-300 adaptive scale (per the case study) -- nothing should fall outside it.
select *
from {{ ref('fct_assessment_attempt') }}
where score < 0 or score > 300
