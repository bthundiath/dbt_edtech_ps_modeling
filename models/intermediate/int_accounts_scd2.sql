-- Grain: one row per distinct account version (a new row each time tier or business_unit changes)
with source as (
    select * from {{ ref('stg_accounts') }}
),

with_change_flag as (
    select
        *,
        case
            when account_tier != lag(account_tier) over (
                partition by account_id order by source_updated_at
            ) then 1
            when business_unit != lag(business_unit) over (
                partition by account_id order by source_updated_at
            ) then 1
            else 0
        end as is_new_version
    from source
),

versioned as (
    select
        *,
        sum(is_new_version) over (
            partition by account_id order by source_updated_at
            rows between unbounded preceding and current row
        ) as version_number
    from with_change_flag
)

select
    {{ generate_surrogate_key(['account_id', 'version_number']) }} as account_sk,
    account_id,
    account_name,
    business_unit,
    industry,
    account_tier,
    source_updated_at as effective_start_date,
    coalesce(
        lead(source_updated_at) over (partition by account_id order by source_updated_at),
        '9999-12-31'
    ) as effective_end_date,
    lead(source_updated_at) over (partition by account_id order by source_updated_at) is null as is_current
from versioned
