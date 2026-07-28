-- Grain: one row per campaign. Purely descriptive and stable, same shape as stg_content/stg_skills.
select
    campaign_id,
    campaign_name,
    campaign_type_cd    as campaign_type,
    channel_desc        as channel,
    start_dt             as start_date,
    end_dt               as end_date
from {{ source('raw', 'campaigns') }}
