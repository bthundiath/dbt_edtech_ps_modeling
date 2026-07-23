{{
    config(materialized='table')
}}

-- Grain: one row per account per subscription snapshot date.
-- Stores raw components (seats_activated, seats_licensed) and days_to_renewal so that
-- fct_account_health_daily -- and the semantic layer on top of it -- can compute
-- seat_activation_rate as a true ratio-of-sums, never averaged here.
select
    account_sk,
    snapshot_date as date_day,
    seats_activated,
    seats_licensed,
    (renewal_date - snapshot_date) as days_to_renewal
from {{ ref('int_subscriptions_with_account') }}
