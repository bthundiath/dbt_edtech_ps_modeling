{{
    config(materialized='table')
}}

select
    account_sk,
    account_id,
    account_name,
    business_unit,
    industry,
    account_tier,
    effective_start_date,
    effective_end_date,
    is_current
from {{ ref('int_accounts_scd2') }}
