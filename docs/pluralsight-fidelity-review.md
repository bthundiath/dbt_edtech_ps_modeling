# Pluralsight fidelity review

A review of this project against **Pluralsight's actual business**, as distinct from a review of its
dbt craft. The dbt craft was never the weak part: the project already carried deliberate
side-by-side reps of SCD2-vs-Type-1, `dbt snapshot`-vs-manual-SCD2, and all four Kimball fact
shapes, across 35 models and 87 tests. (It now stands at 44 models and 146 tests — see Status.)

The weakness is that the project optimized for **pattern coverage** — one of each Kimball shape —
rather than for the business it claims to model. The result reads as a generic B2B-SaaS usage
warehouse with EdTech nouns applied on top. This document is the list of places where a Pluralsight
interviewer would notice, ordered by how quickly they'd notice it.

Companion: [bus-matrix.md](bus-matrix.md).

**Status.** Findings marked ✅ have been closed — [What was actually done](#what-was-actually-done),
at the end of this doc, covers how. The rest are open, and the
[descoped table](#descoped--known-with-the-answer) carries the one-line answer for each. Keeping the
closed findings here rather than deleting them is deliberate: the reasoning is the artifact, not the
checkmark.

## Grounding

The `product_line_cd` values already sitting in [`seeds/raw_content.csv`](../seeds/raw_content.csv)
are real, current Pluralsight offerings. Worth knowing cold, since the project uses the names
without citing them:

- **Cloud Ready** — enterprise cloud upskilling: assess workforce readiness, close cloud skills
  gaps, validate hands-on capability, in a structured program combining assessments, guided paths,
  cert prep, ILT, labs, and sandboxes.
  ([launch](https://www.prnewswire.co.uk/news-releases/pluralsight-launches-cloud-ready-to-help-enterprises-build-ai-ready-cloud-teams-302764915.html))
- **SecureReady** — maps learning and assessments to NIST NICE and the DoD Cyberspace Workforce
  Framework **and to customer org charts**.
  ([launch](https://www.pluralsight.com/newsroom/press-releases/pluralsight-launches-secureready-to-help-organizations-build-job))
- **AI Academy** (launched 2026-03-03) and **AI Sandbox** — sandboxes run real frontier models
  (Claude, GPT, Nova, Llama, Mistral), so a sandbox session carries genuine COGS.
  ([launch](https://www.pluralsight.com/newsroom/press-releases/-pluralsight-launches-new-ai-sandbox--guided-learning--and-enter))
- **Skill IQ / Role IQ** — Skill IQ is the 0–300 assessment the project models correctly. Role IQ
  dashboards are Enterprise-tier only; leaders assign learners *and whole teams* to roles and track
  aggregate role proficiency.
  ([docs](https://help.pluralsight.com/help/role-iq-for-enterprise-plan-managers-and-admins))
- **Author royalties** — a monthly pool allocated by each author's share of total minutes viewed
  across the platform, paid quarterly.
  ([background](https://www.troyhunt.com/on-being-pluralsight-author/))

---

## A. Business fidelity

### A1. ✅ No `minutes_viewed` — the most visible tell

[`fct_learning_event`](../models/marts/fct_learning_event.sql) carries `completion_pct` and nothing
else. Minutes viewed is Pluralsight's consumption currency: it is simultaneously the engagement
metric leaders see, the content-value metric that decides what gets produced, and the allocation
basis for the entire author royalty pool. A learning warehouse for this company without a minutes
measure is missing the unit of account.

### A2. ✅ No Role IQ

Skill IQ is modeled well — one row per attempt, 0–300, with an explicit note that a pre/post-*pair*
grain breaks on a third attempt. But Pluralsight sells **roles**, not just skills.
[`dim_learner.role_title`](../models/marts/dim_learner.sql) is free text; "Security Analyst" appears
four times at account 1002 as four unrelated strings. There is no `dim_role`, no per-skill target
proficiency, and therefore no way to express what a learner is supposed to be good at.

### A3. ✅ No readiness / skills-gap fact

The build log deferred the skill-readiness delta as "computed downstream, intentionally not built
yet." That deferred item *is* the product. Every Ready SKU is sold on closing a measured gap, and a
warehouse that stores the assessment but never the gap stops one join short of the deliverable.

### A4. ✅ `active_learners_7d` / `completions_30d` are not rolling windows

[`fct_account_health_daily.sql:13-14`](../models/marts/fct_account_health_daily.sql) computes plain
per-day aggregates grouped by `date_trunc('day', event_ts)`. There is no 7-day or 30-day window
anywhere in the SQL. The column names assert something the query does not do — the worst kind of
defect, because it is invisible to every test and obvious to anyone who reads it.

### A5. ✅ Semi-additive seat measures are summed

[`account_health.yml`](../models/semantic_models/account_health.yml) declares `agg: sum` on
`seats_licensed` and `seats_activated`. These are balance-like measures on a periodic snapshot: you
sum them across accounts, never across days. Query `seats_licensed` at month grain and you get
roughly 30× the true figure. `seat_activation_rate` looks correct only because the same error
appears in numerator and denominator and cancels — and only while both legs cover identical days,
which the `full outer join` feeding them does not guarantee.

### A6. ✅ The health score is a stub

[`fct_account_health_daily.sql:38`](../models/marts/fct_account_health_daily.sql) emits
`'v2' as health_score_version` and no score. The version column has been carefully maintained for a
number that was never computed.

### A7. Product lines are only a content attribute

Cloud Ready, SecureReady, and AI Academy are **solution SKUs sold to accounts**, not merely labels
on content. `dim_contract.tier_purchased` holds only Starter/Professional/Enterprise. So "is
SecureReady attach driving expansion?" — a question the GTM org would ask weekly — has no join path.

### A8. Framework mapping stops at skills

`skill_framework_map` is the right shape and the right justification. But SecureReady maps *content*
and *org charts* to those frameworks too. There is no content↔skill link (`dim_content.skill_area`
is free text beside a real `dim_skill`) and no learner org hierarchy, so "what content closes the
DCWF gap for this team" is unanswerable in both directions.

---

## B. Missing business processes

Detailed in the [bus matrix](bus-matrix.md#deliberately-not-modeled). Ranked by business value:

1. ✅ **Seat assignment** — was aggregate counts only, with no fact tying a seat to a learner.
   `fct_seat_assignment` now makes "which paid seats were never touched" a where clause.
2. **Renewal / NRR** — bookings exist, churn is a documented *convention* rather than data. No
   renewal-opportunity fact, no ARR bridge, no NRR/GRR.
3. **Author royalty allocation** — the supply side of the marketplace is entirely absent.
4. **Lab / sandbox sessions** — Lab and Sandbox are `content_type` values with no session fact and
   no cost, so gross margin per account is unmodelable.
5. **Content hierarchy** — Path→Course→Module doesn't exist; "Learning Path" is a `content_type`.
6. **Certification attainment, ILT sessions, `dim_date`, B2C segment.**

---

## C. Defects

### C1. ✅ Null-unsafe change detection in the SCD2 — and why the obvious fix is worse

[`int_accounts_scd2.sql:10-15`](../models/intermediate/int_accounts_scd2.sql) detects a new version
with `account_tier != lag(account_tier)`. `!=` against NULL yields NULL, falls through to `else 0`,
and silently misses a real version change whenever a tier or business unit is null.

The obvious fix — swap in `is distinct from` — **breaks the warehouse**. The current null behavior on
each partition's *first* row is exactly what makes `version_number` start at 0, and the surrogate key
is `md5(account_id || '-' || version_number)`. Verified: `md5('1001-0')` = `9bbb6c16…`, which is
account 1001's live `account_sk`. Making the first row null-safe shifts every version 0→1 and rekeys
every fact in the project — the `relationships` test on `fct_learning_event.account_sk` fails for all
40 rows, and the same for three other incremental facts.

The correct fix is an explicit first-row guard with `row_number() = 1`, then `is distinct from` for
the rest: null-safe *and* byte-identical keys. The reasoning matters more than the syntax — a real
warehouse cannot full-refresh a billion-row fact to absorb a silent rekey.

### C2. ✅ Latent duplicate-key bug in the same model

`version_number` is computed per raw row, but the `lead(source_updated_at)` supplying
`effective_end_date` partitions over **raw rows**, not versions. Two consecutive raw rows sharing a
version — a no-op update, extremely common in real CDC streams — produce two rows with the same
`account_sk`, failing the `unique` test and fanning out every date-range join in the project. Today's
seed dodges it only because every raw row happens to be a genuine change.

### C3. ✅ An incremental config that buys nothing and costs correctness

[`fct_account_health_daily.sql:43-45`](../models/marts/fct_account_health_daily.sql) filters
`coalesce(u.date_day, s.date_day) > (select max(date_day) from {{ this }})`. The upstream aggregation
is recomputed in full every run regardless, so the filter saves no work — and it permanently blocks
late-arriving learning events from correcting an already-built day.

### C4. Postgres-only `distinct on`

`fct_content_progress` uses `distinct on`, which does not exist in Snowflake or BigQuery. Worth
flagging if this project is shown to a shop on either.

---

## D. Governance — partly closed

The readiness spine now carries doc blocks with grain statements, a `learning` group with the
intermediates marked `access: private`, an enforced contract on `fct_skill_readiness_monthly`, four
unit tests, an exposure, and a saved query. That was applied as a demonstrated standard on one
subgraph rather than a sweep, so the finding below still stands for the rest of the project.

Zero `description:` on the remaining models and columns. No doc blocks, no model contracts, no
`groups`/`access`, no exposures, no saved queries, no unit tests. The semantic layer is one semantic
model and three metrics, all seat-related.

For a senior conversation this gap matters more than another fact table: the project demonstrates it
can *build* a warehouse but not yet that it can hand one to other people. The unit-test point proved
itself — all 87 original data tests passed while C1 was live, because the seed contains no null
tiers. A data test can only find a defect the current data happens to trigger.

---

## Descoped — known, with the answer

Each of these is real and absent by choice. Being able to say what it would take is the point.

| Gap | What it would take |
|---|---|
| **Author royalty** | `dim_author`, a **weighted** content↔author bridge for co-authored courses, and `fct_author_royalty_monthly` allocating the pool by share of minutes viewed. No longer blocked now A1 is closed — this is the strongest remaining unbuilt pattern. |
| **AI Sandbox COGS** | `fct_sandbox_session` with `compute_cost_usd` and `tokens_consumed`, joined to the account. Turns the warehouse from usage-only into unit-economics, and gross margin per account becomes a metric. |
| **Renewal / NRR** | `fct_renewal_opportunity` as an accumulating snapshot (`window_opens → forecast → closed_won/lost`) — the textbook use of the pattern, which this project demonstrates on learning progress instead. Then an ARR bridge: new + expansion − contraction − churn → NRR. |
| **Product-line entitlement** | A `contract_product_map` bridge (a contract buys several SKUs). Makes A7 answerable and lets account health be reported *per product line*. |
| **Content hierarchy** | `content_path_map` as a self-referencing bridge on `dim_content` plus a `with recursive` flattener. Cheap — the seeds already hold 6 Learning Paths and 19 children. Requires deciding one double-counting rule first: the event stream already records events directly *on* paths (e1 on C101, e7 on C104, …), so rolling child minutes up to the path double-counts unless exactly one level is chosen. |
| **`dim_date`** | A generated calendar with fiscal periods, role-played three ways into `fct_content_progress`. `date_spine` is not this — it is a bare calendar for densifying grains. |
| **Certification, ILT, B2C** | New source domains; each is a straightforward transaction or factless fact. B2C is the structural one — everything here is account-anchored, and individual plans need either an `account_type` discriminator or a conformed `dim_customer` above `dim_account`. |
| **`fct_role_assignment`** | Cut deliberately, not deferred. A single current role is an *attribute*, and `dim_learner` is a Type 1 dimension whose job is holding current attributes. It only becomes a fact if learners hold several roles concurrently with assignment history — and then it should be built as a **factless** fact, which this project would otherwise still be missing. |
| **`content_skill_map`** | Cut deliberately. It would be the third *unweighted* many-to-many bridge and adds no pattern the project doesn't already show. One weighted bridge earns its place; `role_skill_map` is the one, because the readiness fact depends on the weight. |

---

## What was actually done


Everything the project had built up to this point optimized for *pattern coverage* — one of each
Kimball shape, each contrasted with its neighbour (see [patterns.md](patterns.md)). That worked, and
it produced a warehouse that was recognisably generic B2B-SaaS with EdTech nouns bolted on. This is
what changed in response to the findings above; the matrix before and after is in
[bus-matrix.md](bus-matrix.md).

### Defects found and fixed

- **`int_accounts_scd2` change detection was null-unsafe** — `account_tier != lag(account_tier)`
  returns NULL against a null tier, falls to `else 0`, and silently drops a real version change.
  **The obvious fix is a trap.** That same null behaviour on each partition's *first* row is
  precisely why `version_number` starts at 0, and `account_sk` is `md5(account_id || '-' ||
  version_number)` — so swapping in `is distinct from` shifts every version 0→1 and rekeys every
  fact in the project. Fixed with an explicit `row_number() = 1` guard: null-safe *and*
  byte-identical keys, verified by diffing all eight `account_sk` values before and after. The
  argument that matters isn't null safety, it's that a real warehouse cannot full-refresh a
  billion-row fact to absorb a silent rekey.
- **A latent duplicate-key bug in the same model** — `version_number` was computed per raw row but
  `lead()` partitioned over raw rows rather than versions, so any no-op update (ordinary in CDC)
  would emit two rows sharing an `account_sk`. The seed dodged it because every raw row happened
  to be a genuine change. Collapsed to one row per version before `lead()`.
- **`active_learners_7d` / `completions_30d` were not rolling windows** — plain per-day aggregates
  wearing window names. Now real trailing windows over a dense spine
  (`int_account_health_base`), **partitioned by `account_id`, not `account_sk`**. That distinction
  is the good story here: partitioning by the surrogate key restarts the window at every SCD2
  boundary. Reproduce it on account 1004, which changes tier on 2025-08-01:

  ```sql
  with w as (
    select date_day, account_sk, minutes_viewed,
      sum(minutes_viewed) over (partition by account_id order by date_day rows between 29 preceding and current row) as correct_30d,
      sum(minutes_viewed) over (partition by account_sk order by date_day rows between 29 preceding and current row) as buggy_30d
    from analytics.int_account_health_base where account_id = 1004
  )
  select * from w where date_day between '2025-07-29' and '2025-08-07' order by date_day;
  ```

  `correct_30d` holds at 48 across the boundary; `buggy_30d` drops to 0 on 08-01. (Note the CTE:
  `WHERE` is applied *before* window functions, so filtering and windowing in one query silently
  gives you neither.)
- **The health score never existed** — `'v2' as health_score_version` with no score. Now computed
  from activation, engagement, and completion components, with the components kept as columns so
  the weights can change without a backfill.
- **Semi-additive seat measures were summed.** `agg: sum` on `seats_licensed` over a periodic
  snapshot returned December 2025 as **20,615** licensed seats against a true **665** — exactly
  31×. Fixed with MetricFlow's `non_additive_dimension` (`window_choice: max`), where
  `window_groupings: [account]` is load-bearing: without it MetricFlow takes a single global max
  date and sums only that day.

  **Second chapter.** MetricFlow was later retired in favour of Cube Core, which has no
  equivalent declaration. The semantics had to move out of the semantic layer and into the data:
  `int_account_health_base` now marks each account's closing snapshot with `is_month_end`, and
  Cube sums `seats_licensed` filtered to that flag. Same answer — 665 — reached by modelling
  rather than declaring. See [semantic-context-layer.md](semantic-context-layer.md).
- **The incremental config on `fct_account_health_daily` bought nothing and blocked late-arriving
  data.** Replaced with a genuine **lookback**: read 58 days back, emit from 29 days back, let
  merge rewrite in place. A rolling window and a forward-only watermark are contradictory — the
  first 29 new days need history the watermark excluded.

### Business fidelity added

- **`minutes_viewed`** through the whole event chain. Pluralsight's consumption currency — the
  engagement metric, the content-value signal, and the basis on which the author royalty pool is
  allocated — and the model had no measure for it. Carried as *incremental* minutes per event, not
  cumulative-to-date, because everything downstream sums it.

  The rollout is the interesting part. `fct_learning_event` sets `on_schema_change='fail'` and
  errored loudly, as designed. Its two children **did not set it**, so they inherited the default
  `ignore` — and with `incremental_strategy='merge'` dbt builds the DML column list from the
  *target* relation, meaning the new column would have been **silently dropped**: no error, no
  warning, a model that looks healthy and reports no minutes. Both now set it explicitly. One
  model screaming while its child lies is the argument for setting it everywhere.
- **`dim_role` + `role_skill_map`** — Pluralsight sells Role IQ, not just Skill IQ, and
  `dim_learner.role_title` was free text ("Security Analyst" appeared four times at account 1002 as
  four unrelated strings). `role_skill_map` is the project's first **weighted** bridge: its
  `target_proficiency` sits on the same 0–300 Skill IQ scale as `fct_assessment_attempt.score`,
  which is what turns "related to" into arithmetic. `role_id` is resolved by joining `stg_roles` on
  the title text — the same conform-once-upstream idiom already used for `skill_name` → `skill_id`,
  deliberately not solved by adding a `role_id` column to the seed.
- **`fct_skill_readiness_monthly`** — the flagship, and the gap the build log had explicitly
  deferred as "computed downstream" (see A3). Grain: learner × skill × month. The non-trivial part is carry-forward:
  a Skill IQ persists between assessments, but **Postgres has no `IGNORE NULLS`**, so
  `last_value(...) ignore nulls` is unavailable. Done with a running count of non-nulls as an
  island key — each island holds exactly one non-null at its start, so `max()` within the island is
  the last known value. Also: the month's score is the **latest** attempt, not the highest, because
  a declining re-score is real information.

  `table`, not incremental, and the reason is the point: a late-arriving attempt doesn't add a
  month, it *rewrites every subsequent month* through the carry-forward. There is no correct
  watermark — a sharper version of the argument `fct_content_progress` already makes.
- **`fct_seat_assignment`** — the licensed → assigned → activated → engaged funnel, which existed
  only as aggregate counts. Accumulating snapshot; later milestones are *derived* from the event
  stream rather than copied from the seed, which is what makes it one. Built as a plain `table`
  and framed as the materialization contrast against `fct_content_progress`: same pattern, opposite
  volume, opposite call. **It does not reconcile with `fct_subscription_snapshot.seats_activated`**
  — that column is a synthetic ramp toward hundreds of seats, this fact has 21 real named
  assignments. Different scopes, documented in the model header rather than discovered later.

### Governance, on the new subgraph only

Applied as a demonstrated standard on one coherent subgraph rather than a project-wide sweep:
a `learning` group with the intermediates marked `access: private` (dbt refuses a cross-group
`ref()` at parse time), an **enforced contract** on `fct_skill_readiness_monthly`, doc-block
descriptions with explicit grain statements, an exposure, and a saved query.

The **unit tests** are the part that earns its place. Every one of the original 87 data tests
passed while the SCD2 null bug was live, because the seed contains no null tiers — a data test can
only find a defect the current data happens to trigger. `scd2_detects_version_change_into_null_tier`
catches it on fixed inputs, and `scd2_first_row_is_version_zero_not_one` pins
`md5('9002-0')` so the key-stability guard cannot be removed silently. Verified by reintroducing
the bug: both fail, and pass again when reverted.

### The demo

Beta Corp (account 1002) is the SecureReady account, with four Security Analysts. The role targets
Incident Response at 180:

```sql
select f.learner_id, s.skill_name, f.current_skill_iq, f.target_proficiency, f.skill_gap
from analytics.fct_skill_readiness_monthly f
join analytics.dim_learner l on l.learner_id = f.learner_id
join analytics.dim_role    r on r.role_id    = f.role_id
join analytics.dim_skill   s on s.skill_id   = f.skill_id
where l.account_id = 1002 and r.role_name = 'Security Analyst'
  and f.month_start = '2025-12-01' and f.is_role_target
  and s.skill_name = 'Incident Response'
order by f.skill_gap desc nulls first;
```

`L2004` and `L2006` return a null Skill IQ — never assessed, which is the finding rather than
missing data, and usually more urgent than a large gap. `L2002` sits at 142 against 180.
`L2001` reaches 187, having gone 96 → 187 across two attempts. Watch the carry-forward hold 96
from March through August and step to 187 in September by dropping the `month_start` filter.

### Still not built

Everything in the [descoped table](#descoped--known-with-the-answer) above stands, with one change:
author royalty allocation is no longer blocked, now that `minutes_viewed` exists to allocate on.
That makes it the strongest remaining unbuilt pattern — a weighted content↔author bridge for
co-authored courses, plus a monthly pool allocation.
