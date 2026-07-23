{#
    Local stand-in for dbt_utils.unique_combination_of_columns -- same reason as
    generate_surrogate_key: no network access to install the package here.
#}
{% test unique_combination_of_columns(model, combination_of_columns) %}

with validation as (
    select
        {{ combination_of_columns | join(', ') }},
        count(*) as n_records
    from {{ model }}
    group by {{ combination_of_columns | join(', ') }}
)

select *
from validation
where n_records > 1

{% endtest %}
