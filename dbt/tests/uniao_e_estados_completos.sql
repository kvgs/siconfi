-- Falha se a União ou algum estado ficar sem receita, saúde ou educação.
-- Foi assim que apareceram RN 2015 e BA 2016, com o nome da coluna diferente.

select ano, cod_ibge, nome, receita, despesa_saude, despesa_educacao
from {{ ref('indicadores_ente_ano') }}
where esfera in ('U', 'E')
  and (receita is null or despesa_saude is null or despesa_educacao is null)
