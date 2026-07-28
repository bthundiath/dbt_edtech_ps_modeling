-- Grain: one row per booking line, as it lands from the source system.
select
    booking_id,
    acct_id             as account_id,
    contract_id,
    booking_type_cd     as booking_type,
    booking_dt          as booking_date,
    arr_amount_usd      as arr_amount,
    source_updated_at
from {{ source('raw', 'bookings') }}
