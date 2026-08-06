# Bus matrix

The project has always been *about* a bus matrix; it had never drawn one. This is it — the state
before the readiness spine, then the state now that it has landed.

A bus matrix is business processes down the side, conformed dimensions across the top. Its value is
not documentation; it's that the blank cells are the roadmap and the filled columns are the proof
that two facts can be compared. A dimension that appears in exactly one row is not conformed — it's
a local lookup table wearing a `dim_` prefix.

## Before the readiness spine

| # | Business process | Fact | Type | account | learner | content | skill | contract | campaign | date |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Content consumption | `fct_learning_event` | transaction | ● | ● | ● | | | | `event_ts` |
| 2 | Skill assessment | `fct_assessment_attempt` | transaction | ● | ● | | ● | | | `attempt_ts` |
| 3 | Content progress | `fct_content_progress` | accumulating snapshot | ● | ● | ● | | | | 3 roles |
| 4 | Learner engagement | `fct_learner_engagement_daily` | periodic snapshot | ● | ● | | | | | `date_day` |
| 5 | Account health | `fct_account_health_daily` | periodic snapshot | ● | | | | | | `date_day` |
| 6 | Subscription seats | `fct_subscription_snapshot` | periodic snapshot | ● | | | | | | `date_day` |
| 7 | Bookings | `fct_bookings` | transaction | ● | | | | ● | | `booking_date` |
| 8 | Campaign response | `fct_campaign_response` | factless | ● | | | | | ● | `response_ts` |
| | **Conformance** | | | **8/8** | **4/8** | **2/8** | **1/8** | **1/8** | **1/8** | **0/8** |

Bridge: `skill_framework_map` (skill × framework, unweighted — one skill maps to NIST NICE, DCWF,
and SANS Critical Skills simultaneously, which is why it can't be a column on `dim_skill`).

### What the columns say

**`dim_account` is the only genuinely conformed dimension.** Every fact resolves to `account_sk`
through the same SCD2 date-range join, and that consistency is the project's real achievement — you
can drill across all eight processes on one account version.

**`dim_skill` at 1/8 is the headline gap.** For a company that sells skill *readiness*, the skill
dimension touching exactly one fact means the warehouse cannot answer its own product question.
Content has a free-text `skill_area` sitting next to a real `dim_skill` it doesn't join to.

**There is no date dimension.** Every fact carries a bare timestamp. `fct_content_progress` has
three date roles (`started_at`, `last_activity_at`, `completed_at`) with nothing to role-play
against, and there is no fiscal calendar for a business whose renewals cluster by quarter.
`date_spine` exists, but it is a bare calendar used to densify grains — not a `dim_date` with
fiscal periods or role-playing.

**Rows 4, 5, and 6 are the same measurement at three grains**, which is fine and deliberate — but it
means five of eight processes are variations on "usage rolled up," while whole business processes
below are absent entirely.

## Current state

The readiness spine is built. Additions are marked **+**. Descoped processes are listed after.

| # | Business process | Fact | Type | account | learner | content | skill | **role** | contract | campaign |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Content consumption | `fct_learning_event` | transaction | ● | ● | ● | | | | |
| 2 | Skill assessment | `fct_assessment_attempt` | transaction | ● | ● | | ● | | | |
| 3 | Content progress | `fct_content_progress` | accumulating | ● | ● | ● | | | | |
| 4 | Learner engagement | `fct_learner_engagement_daily` | periodic | ● | ● | | | | | |
| 5 | Account health | `fct_account_health_daily` | periodic | ● | | | | | | |
| 6 | Subscription seats | `fct_subscription_snapshot` | periodic | ● | | | | | | |
| 7 | Bookings | `fct_bookings` | transaction | ● | | | | | ● | |
| 8 | Campaign response | `fct_campaign_response` | factless | ● | | | | | | ● |
| **9** | **Skill readiness** | **`fct_skill_readiness_monthly`** | **periodic** | **+** | **+** | | **+** | **+** | | |
| **10** | **Seat assignment** | **`fct_seat_assignment`** | **accumulating** | **+** | **+** | | | | **+** | |
| | **Conformance** | | | **10/10** | **6/10** | **2/10** | **2/10** | **1/10** | **2/10** | **1/10** |

New bridge: `role_skill_map` (role × skill, **weighted** with `target_proficiency` on the 0–300
Skill IQ scale). The weight is what distinguishes it from `skill_framework_map` and what makes the
readiness gap computable — a bridge with no weight can only answer "is this related to that."

`dim_learner` gains `role_id` as a conformed FK alongside the existing free-text `role_title`,
turning twelve repeated job-title strings into a dimension.

### Why these two and not the other twelve

Row 9 is the process Pluralsight actually sells. Cloud Ready and SecureReady are marketed as
"assess workforce readiness, close skills gaps, validate capability" — that is a fact table, and it
was the one the project's README explicitly deferred. Row 10 is the number every CSM opens the
renewal conversation with: of the seats you bought, how many are assigned, and of those, how many
were ever used.

Together they complete a single spine — **seats sold → seats assigned → learners assessed → role
readiness → account health** — rather than adding two more disconnected rows. Breadth was already
this project's strength and its weakness.

## Deliberately not modeled

Each of these is a real Pluralsight business process. They are absent by choice, not oversight; see
[pluralsight-fidelity-review.md](pluralsight-fidelity-review.md) for what each would take.

| Process | Grain it would have | Why it's interesting |
|---|---|---|
| Author royalty allocation | author × month | Weighted content↔author bridge (co-authored courses) + pool allocation by share of minutes viewed |
| Lab / sandbox sessions | session | Real COGS — AI Sandbox runs frontier models, so gross margin per account becomes computable |
| Renewal / churn | renewal opportunity | The textbook accumulating snapshot; makes NRR/GRR real instead of a lapsed-renewal convention |
| Product-line entitlement | contract × product line | Whether an account bought SecureReady — currently unanswerable |
| Content hierarchy | parent × child content | Path→Course→Module; a self-referencing bridge plus a recursive flattener |
| Certification attainment | learner × certification | The outcome the Ready programs are actually measured on |
| Instructor-led training | session × attendee | Factless attendance |
| Date | day | Fiscal calendar and role-playing dates |
| B2C / individual | — | Everything here is account-anchored; individual plans have no home |
