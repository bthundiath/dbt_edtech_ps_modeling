-- Grain: one row per seat assignment. A learner can hold more than one over time -- L1002 is
-- assigned a seat at account 1001, has it deactivated when they move, and is assigned a fresh one
-- at account 1002. So learner_id is NOT unique here, and shouldn't be.
select
    seat_assignment_id,
    acct_id        as account_id,
    contract_id,
    learner_id,
    assigned_dt    as assigned_at,
    first_login_dt as first_login_at,
    deactivated_dt as deactivated_at,
    seat_type_cd   as seat_type
from {{ source('raw', 'seat_assignments') }}
