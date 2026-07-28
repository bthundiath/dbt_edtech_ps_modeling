{{
    config(materialized='table')
}}

-- Grain: one row per campaign. Plain conformed dim, same shape as dim_content -- nothing to
-- historize, nothing to join.
select
    campaign_id,
    campaign_name,
    campaign_type,
    channel,
    start_date,
    end_date
from {{ ref('stg_campaigns') }}
