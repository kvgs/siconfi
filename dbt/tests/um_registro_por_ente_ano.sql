-- Falha se algum ente aparecer mais de uma vez no mesmo ano (ou na mesma função).
-- Uma duplicata dobraria os valores no painel.

select 'entes_ano' as modelo, ano, cod_ibge, count(*) as linhas
from {{ ref('entes_ano') }}
group by ano, cod_ibge
having count(*) > 1

union all

select 'receitas', ano, cod_ibge, count(*)
from {{ ref('receitas') }}
group by ano, cod_ibge
having count(*) > 1

union all

select concat('despesas: ', funcao), ano, cod_ibge, count(*)
from {{ ref('despesas_saude_educacao') }}
group by funcao, ano, cod_ibge
having count(*) > 1

union all

select 'indicadores_ente_ano', ano, cod_ibge, count(*)
from {{ ref('indicadores_ente_ano') }}
group by ano, cod_ibge
having count(*) > 1
