-- Referências por ano para comparar os entes: Brasil (soma dos 27 estados),
-- cada região (soma dos seus estados) e o conjunto dos municípios de SP.
-- Os indicadores são PONDERADOS: soma das receitas ÷ soma das populações.
-- (A média simples dos estados daria a Roraima o mesmo peso de São Paulo.)
-- Valores marcados como suspeitos e lacunas ficam de fora: cada indicador
-- usa só os entes que têm aquele valor válido (e a população desses entes).

with base as (
    -- Troca os valores suspeitos por nulo SÓ para o cálculo das referências.
    select
        ano,
        data_ano,
        esfera,
        regiao,
        populacao,
        if(receita_suspeita, null, receita) as receita,
        if(saude_suspeita, null, despesa_saude) as despesa_saude,
        if(educacao_suspeita, null, despesa_educacao) as despesa_educacao,
        if(receita_suspeita, null, receita_real) as receita_real,
        if(saude_suspeita, null, despesa_saude_real) as despesa_saude_real,
        if(educacao_suspeita, null, despesa_educacao_real) as despesa_educacao_real
    from {{ ref('indicadores_ente_ano') }}
),

grupos as (
    select 'Brasil' as nivel, 'Brasil (estados)' as grupo, base.*
    from base where esfera = 'E'
    union all
    select 'Região', regiao, base.*
    from base where esfera = 'E'
    union all
    select 'Municípios de SP', 'Municípios de SP', base.*
    from base where esfera = 'M'
)

select
    ano,
    data_ano,
    nivel,
    grupo,
    count(*) as entes,
    sum(populacao) as populacao,
    sum(receita) as receita,
    sum(despesa_saude) as despesa_saude,
    sum(despesa_educacao) as despesa_educacao,

    safe_divide(sum(receita), sum(if(receita is not null, populacao, null))) as receita_por_habitante,
    safe_divide(sum(despesa_saude), sum(if(despesa_saude is not null, populacao, null))) as saude_por_habitante,
    safe_divide(sum(despesa_educacao), sum(if(despesa_educacao is not null, populacao, null))) as educacao_por_habitante,

    -- Percentual: só entes com a despesa E a receita válidas, nos dois lados da divisão.
    safe_divide(
        sum(if(receita is not null, despesa_saude, null)),
        sum(if(despesa_saude is not null, receita, null))
    ) as pct_receita_saude,
    safe_divide(
        sum(if(receita is not null, despesa_educacao, null)),
        sum(if(despesa_educacao is not null, receita, null))
    ) as pct_receita_educacao,

    safe_divide(sum(receita_real), sum(if(receita_real is not null, populacao, null))) as receita_por_habitante_real,
    safe_divide(sum(despesa_saude_real), sum(if(despesa_saude_real is not null, populacao, null))) as saude_por_habitante_real,
    safe_divide(sum(despesa_educacao_real), sum(if(despesa_educacao_real is not null, populacao, null))) as educacao_por_habitante_real
from grupos
group by ano, data_ano, nivel, grupo
