-- Falha se algum ano não tiver exatamente 27 estados (26 + DF).

select ano, count(*) as estados
from {{ ref('indicadores_ente_ano') }}
where esfera = 'E'
group by ano
having count(*) != 27
