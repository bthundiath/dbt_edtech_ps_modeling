-- Grain: one row per campaign response, now carrying the account version that was current on
-- the response timestamp. Same date-range resolution pattern as int_learning_events_with_account
-- (response_ts is a timestamp, not a plain date, so no ::date cast is needed here).
select
    r.response_id,
    r.campaign_id,
    a.account_sk,
    r.response_type,
    r.response_ts
from {{ ref('stg_campaign_responses') }} r
left join {{ ref('int_accounts_scd2') }} a
    on r.account_id = a.account_id
    and r.response_ts >= a.effective_start_date
    and r.response_ts < a.effective_end_date
