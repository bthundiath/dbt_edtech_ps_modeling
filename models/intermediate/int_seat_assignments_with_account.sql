-- Grain: one row per seat assignment, resolved to the account version current on the assignment
-- date. Sixth use of the project's date-range join idiom -- ::date on both sides, because
-- assigned_at is a plain date and effective_start_date is an 08:00 timestamp (see README).
select
    s.seat_assignment_id,
    s.account_id,
    a.account_sk,
    s.contract_id,
    s.learner_id,
    s.assigned_at,
    s.first_login_at,
    s.deactivated_at,
    s.seat_type
from {{ ref('stg_seat_assignments') }} s
left join {{ ref('int_accounts_scd2') }} a
    on s.account_id = a.account_id
    and s.assigned_at >= a.effective_start_date::date
    and s.assigned_at <  a.effective_end_date::date
