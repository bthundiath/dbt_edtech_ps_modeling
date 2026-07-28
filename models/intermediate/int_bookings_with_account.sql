-- Grain: one row per booking line, now carrying the account version that was current on the
-- booking date. booking_date is a plain date (not a timestamp) so the effective-date range gets
-- cast to ::date on both sides -- the same SCD2 gotcha noted for int_subscriptions_with_account
-- (a booking dated the same calendar day an account version opens would otherwise fall before
-- that version's timestamped effective_start_date and miss the match).
select
    b.booking_id,
    b.account_id,
    a.account_sk,
    b.contract_id,
    b.booking_type,
    b.booking_date,
    b.arr_amount
from {{ ref('stg_bookings') }} b
left join {{ ref('int_accounts_scd2') }} a
    on b.account_id = a.account_id
    and b.booking_date >= a.effective_start_date::date
    and b.booking_date < a.effective_end_date::date
