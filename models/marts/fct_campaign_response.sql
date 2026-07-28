{{
    config(materialized='table')
}}

-- Grain: one row per account's response to a campaign touch (registered/attended/clicked/
-- converted). A self-invented extension -- the case study doc scopes a product/behavioral
-- domain and an enterprise/GTM domain, but no marketing domain -- added here to rehearse the
-- same bus-matrix shape a third time: account_sk stamped at response time via the same
-- date-range resolution pattern used everywhere else, dim_campaign as its own conformed
-- dimension, dim_account as the bridge back into GTM/product reporting.
select
    response_id,
    campaign_id,
    account_sk,
    response_type,
    response_ts
from {{ ref('int_campaign_responses_with_account') }}
