{#
    A trimmed-down stand-in for dbt_utils.generate_surrogate_key.
    Using this instead of the dbt_utils package because `dbt deps` can't reach
    hub.getdbt.com from this machine (SSL verification blocked, likely a corporate
    proxy) -- same idea (md5 hash of the concatenated, null-safe field list), just
    inlined so the project has no external package dependency.
#}
{% macro generate_surrogate_key(field_list) -%}
md5(concat_ws('-',
    {%- for field in field_list %}
    coalesce(cast({{ field }} as varchar), '_null_'){{ "," if not loop.last }}
    {%- endfor %}
))
{%- endmacro %}
