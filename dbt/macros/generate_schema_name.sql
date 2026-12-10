{#
  Por padrão, o dbt junta o dataset do profile com o schema do modelo
  (ex.: dbt_dev_silver). Esta macro usa só o nome definido no modelo
  (silver, gold), para os datasets terem nomes limpos.
  No target "ci" (GitHub Actions), acrescenta o prefixo ci_ (ci_silver, ci_gold):
  o CI testa em datasets separados e nunca mexe nas tabelas que o painel lê.
#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- elif target.name == 'ci' -%}
        ci_{{ custom_schema_name | trim }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
