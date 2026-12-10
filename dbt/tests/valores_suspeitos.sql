-- Aviso (não erro): lista os valores marcados como suspeitos
-- (mais de 3x acima ou abaixo da mediana do próprio ente).
-- Serve para acompanhar, a cada carga, se surgiram casos novos.
{{ config(severity='warn') }}

select ano, nome, esfera, receita, despesa_saude, despesa_educacao,
       receita_suspeita, saude_suspeita, educacao_suspeita
from {{ ref('indicadores_ente_ano') }}
where receita_suspeita or saude_suspeita or educacao_suspeita
