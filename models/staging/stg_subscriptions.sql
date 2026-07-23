-- Grain: one row per subscription per periodic snapshot (raw, not yet resolved to an account version)
select
    sub_id              as subscription_id,
    acct_id             as account_id,
    seats_licensed_ct   as seats_licensed,
    seats_activated_ct  as seats_activated,
    plan_tier_cd        as plan_tier,
    renewal_dt          as renewal_date,
    snapshot_dt         as snapshot_date,
    source_updated_at   as source_updated_at
from {{ source('raw', 'subscriptions') }}
