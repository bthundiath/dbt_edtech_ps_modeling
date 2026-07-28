{{
    config(materialized='table')
}}

-- Grain: one row per contract. Descriptive attributes only (term, dates, tier purchased) and
-- stable once signed -- a mid-contract true-up moves dim_account's tier/seats, not this row.
-- Plain conformed dim, same shape as dim_content: nothing to historize, nothing to join.
select
    contract_id,
    account_id,
    contract_term_months,
    start_date,
    end_date,
    tier_purchased
from {{ ref('stg_contracts') }}
