-- Grain: one row per account's response to a campaign touch, as it lands from the source system.
select
    response_id,
    campaign_id,
    acct_id             as account_id,
    response_type_cd    as response_type,
    response_ts,
    source_updated_at
from {{ source('raw', 'campaign_responses') }}
