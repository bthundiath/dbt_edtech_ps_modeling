-- Grain: one row per subscription snapshot, resolved to the account version current on the snapshot date
-- Not in the original worked example, but the mart layer's fct_account_health_daily reads from
-- ref('fct_subscription_snapshot'), which is never defined there -- this fills that gap the same
-- way int_learning_events_with_account does: the date-range join to the SCD2 dimension happens once, here.
select
    s.subscription_id,
    s.account_id,
    a.account_sk,
    s.seats_licensed,
    s.seats_activated,
    s.plan_tier,
    s.renewal_date,
    s.snapshot_date
from {{ ref('stg_subscriptions') }} s
left join {{ ref('int_accounts_scd2') }} a
    on s.account_id = a.account_id
    and s.snapshot_date >= a.effective_start_date::date
    and s.snapshot_date < a.effective_end_date::date
