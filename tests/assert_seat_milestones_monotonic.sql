-- Singular test: an accumulating snapshot's milestones must only ever move forward in time.
--
-- This is the test that actually protects the pattern. Milestones are filled in from different
-- sources on different runs -- assigned_at and first_login_at from the provisioning feed,
-- first_content_at and first_completion_at derived from the event stream -- so nothing structural
-- stops a later milestone landing before an earlier one. When that happens the lag measures go
-- negative and the funnel silently inverts. Nulls are fine at every stage (a milestone not yet
-- reached), which is why each clause guards for them rather than relying on comparison semantics.
select
    seat_assignment_id,
    assigned_at,
    first_login_at,
    first_content_at,
    first_completion_at,
    deactivated_at
from {{ ref('fct_seat_assignment') }}
where first_login_at      < assigned_at
   or first_content_at    < assigned_at
   or first_completion_at < first_content_at
   or (deactivated_at is not null and deactivated_at < assigned_at)
   or (deactivated_at is not null and first_content_at >= deactivated_at)
