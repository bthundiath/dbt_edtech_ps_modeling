-- Grain: one row per contract. Purely descriptive and stable once signed -- no SCD needed here.
select
    contract_id,
    acct_id                    as account_id,
    contract_term_months_ct    as contract_term_months,
    start_dt                   as start_date,
    end_dt                     as end_date,
    tier_purchased_cd          as tier_purchased,
    source_updated_at
from {{ source('raw', 'contracts') }}
