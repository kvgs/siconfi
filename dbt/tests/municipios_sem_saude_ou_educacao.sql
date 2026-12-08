-- Aviso (não erro): municípios sem o valor de saúde ou de educação.
-- Existem lacunas conhecidas na fonte (ex.: Jaú 2015). O aviso lista todas a cada execução,
-- para que lacunas novas não passem despercebidas.
{{ config(severity='warn') }}

select ano, cod_ibge, nome, despesa_saude, despesa_educacao
from {{ ref('indicadores_ente_ano') }}
where esfera = 'M'
  and (despesa_saude is null or despesa_educacao is null)
