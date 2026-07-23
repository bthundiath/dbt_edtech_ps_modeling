-- Grain: one row per account per source change event (raw, not yet deduped or historized)
select
    acct_id            as account_id,
    acct_name           as account_name,
    business_unit_cd    as business_unit,
    industry_desc       as industry,
    account_tier_cd     as account_tier,
    seats_licensed_ct   as seats_licensed,
    source_updated_at   as source_updated_at
from {{ source('raw', 'accounts') }}
