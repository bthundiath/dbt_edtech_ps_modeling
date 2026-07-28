{{
    config(materialized='table')
}}

-- Grain: one row per booking line, typed new_business / expansion / contraction / renewal.
-- Plain table -- booking volume is low next to learning events, same materialization rationale
-- as fct_assessment_attempt. Churn is a lapsed-renewal convention (a contract whose renewal
-- window closes with no matching renewal booking), not a booking_type of its own -- there's no
-- literal "churn" row stored here.
select
    booking_id,
    account_sk,
    contract_id,
    booking_type,
    booking_date,
    arr_amount
from {{ ref('int_bookings_with_account') }}
