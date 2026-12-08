{#
  Por padrão, o dbt junta o dataset do profile com o schema do modelo
  (ex.: dbt_dev_silver). Esta macro usa só o nome definido no modelo
  (silver, gold), para os datasets terem nomes limpos.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
