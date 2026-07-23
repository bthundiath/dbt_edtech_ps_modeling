{{
    config(materialized='table')
}}

select
    content_id,
    content_name,
    content_type,
    product_line,
    skill_area
from {{ ref('stg_content') }}
