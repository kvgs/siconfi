-- Falha se, em algum ano, o grupo Brasil não tiver 27 estados
-- ou se as 5 regiões juntas não somarem 27 estados.

select ano, nivel, sum(entes) as total_estados
from {{ ref('referencias_ano') }}
where nivel in ('Brasil', 'Região')
group by ano, nivel
having sum(entes) != 27
