{#
    Default dbt behavior concatenates target.schema + custom_schema_name (e.g. "analytics_pluralsight_raw").
    Overriding so a +schema config is used verbatim -- this is what puts the seeded
    raw tables in exactly "pluralsight_raw" so they line up with _staging__sources.yml,
    and it's a common enough override to be worth seeing in a fundamentals project.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}

    {%- set default_schema = target.schema -%}
    {%- if custom_schema_name is none -%}

        {{ default_schema }}

    {%- else -%}

        {{ custom_schema_name | trim }}

    {%- endif -%}

{%- endmacro %}
