-- Um registro por ente e ano, com a população do próprio RREO.
-- A população da União vem errada (ou nula) na fonte: usamos a soma dos 27 estados.

with rreo as (
    select
        exercicio as ano,
        cod_ibge,
        any_value(esfera) as esfera,
        any_value(trim(uf)) as uf,
        max(populacao) as populacao_fonte
    from {{ source('bronze', 'rreo') }}
    where esfera in ('U', 'E', 'M')  -- 'C' = consórcios, que vêm com o código do município-sede
    group by exercicio, cod_ibge
),

populacao_estados as (
    select ano, sum(populacao_fonte) as populacao_brasil
    from rreo
    where esfera = 'E'
    group by ano
),

cadastro as (
    select
        cod_ibge,
        trim(ente) as nome,
        case trim(regiao)
            when 'NO' then 'Norte'
            when 'NE' then 'Nordeste'
            when 'SE' then 'Sudeste'
            when 'SU' then 'Sul'
            when 'CO' then 'Centro-Oeste'
            when 'BR' then 'Brasil'
        end as regiao,
        trim(capital) = '1' as capital
    from {{ source('bronze', 'entes') }}
)

select
    rreo.ano,
    rreo.cod_ibge,
    cadastro.nome,
    rreo.esfera,
    rreo.uf,
    cadastro.regiao,
    cadastro.capital,
    case
        when rreo.esfera = 'U' then populacao_estados.populacao_brasil
        else rreo.populacao_fonte
    end as populacao
from rreo
left join populacao_estados using (ano)
left join cadastro using (cod_ibge)
