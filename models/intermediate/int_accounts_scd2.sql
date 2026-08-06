-- Grain: one row per distinct account version (a new row each time tier or business_unit changes)
--
-- Two subtleties here, both about not breaking things that already work.
--
-- 1. NULL-SAFE CHANGE DETECTION, WITHOUT REKEYING THE WAREHOUSE.
--    This used to read `account_tier != lag(account_tier)`. `!=` against NULL yields NULL, so a
--    null tier or business_unit fell through to `else 0` and a real version change was silently
--    missed. The obvious fix -- swap in `is distinct from` -- is WRONG here, and the reason is
--    worth knowing: on each partition's first row `lag()` is null, so the old `!=` returned NULL
--    there too, fell to `else 0`, and that is precisely why version_number starts at 0. Since
--    account_sk is md5(account_id || '-' || version_number), making the first row null-safe would
--    shift every version 0 -> 1 and rekey EVERY account_sk in the project -- failing the
--    relationships test on all 40 fct_learning_event rows plus three other incremental facts,
--    which keep their old keys on existing rows and would get new ones on new rows.
--    So: an explicit first-row guard, then `is distinct from` for the rest. Null-safe AND
--    byte-identical keys. In a real warehouse you cannot full-refresh a billion-row fact just to
--    absorb a silent rekey, which is the actual argument for caring about this.
--
-- 2. lead() MUST PARTITION OVER VERSIONS, NOT RAW ROWS.
--    version_number is computed per raw row, but effective_end_date comes from lead(). If two
--    consecutive raw rows ever share a version -- a no-op update, extremely common in real CDC
--    streams -- you'd emit two rows with the same account_sk, failing the `unique` test and
--    fanning out every date-range join downstream. Today's seed happens to dodge it because every
--    raw row is a genuine change. `versions` below collapses to one row per version first, so the
--    model is correct for a source that isn't so well-behaved.
with source as (
    select * from {{ ref('stg_accounts') }}
),

with_change_flag as (
    select
        *,
        case
            when row_number() over (
                partition by account_id order by source_updated_at
            ) = 1 then 0
            when account_tier is distinct from lag(account_tier) over (
                partition by account_id order by source_updated_at
            ) then 1
            when business_unit is distinct from lag(business_unit) over (
                partition by account_id order by source_updated_at
            ) then 1
            else 0
        end as is_new_version
    from source
),

numbered as (
    select
        *,
        sum(is_new_version) over (
            partition by account_id order by source_updated_at
            rows between unbounded preceding and current row
        ) as version_number
    from with_change_flag
),

versions as (
    -- one row per (account_id, version_number): the earliest raw row in that version, since
    -- that is the row whose source_updated_at opens the version's effective range
    select distinct on (account_id, version_number)
        account_id,
        version_number,
        account_name,
        business_unit,
        industry,
        account_tier,
        source_updated_at
    from numbered
    order by account_id, version_number, source_updated_at
)

select
    {{ generate_surrogate_key(['account_id', 'version_number']) }} as account_sk,
    account_id,
    account_name,
    business_unit,
    industry,
    account_tier,
    source_updated_at as effective_start_date,
    coalesce(
        lead(source_updated_at) over (partition by account_id order by version_number),
        '9999-12-31'
    ) as effective_end_date,
    lead(source_updated_at) over (partition by account_id order by version_number) is null as is_current
from versions
