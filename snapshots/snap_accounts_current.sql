{#
    Contrast piece for the "why SCD2-in-SQL and not dbt snapshot" question.

    raw.accounts (seeds/raw_accounts.csv) is already a change-event stream -- one row per
    account per historical change, with its own source_updated_at. That's why
    int_accounts_scd2.sql resolves it with plain window functions: the history already
    exists in the raw data: there's nothing to capture over time, only to *shape*.

    raw.accounts_current (seeds/raw_accounts_current.csv) is the opposite: one row per
    acct_id, overwritten in place, simulating a live operational table replica that only
    ever shows *today's* state. There is no way to derive history from a single snapshot
    of that table with SQL alone -- the history has to be built by dbt itself, run over
    run, which is exactly what `dbt snapshot` does: each time it runs, it diffs the
    current source row against the last-captured row (by unique_key) and, if
    source_updated_at moved forward, closes out the old row (sets dbt_valid_to) and
    inserts a new open one (dbt_valid_to null == current).
#}
{% snapshot snap_accounts_current %}

{{
    config(
        target_schema='snapshots',
        unique_key='acct_id',
        strategy='timestamp',
        updated_at='source_updated_at',
    )
}}

select * from {{ source('raw', 'accounts_current') }}

{% endsnapshot %}
