-- Receita total (exceto intraorçamentária) acumulada no ano, por ente.
-- Fonte: RREO Anexo 01, 6º bimestre, coluna "Até o Bimestre (c)".

select
    exercicio as ano,
    cod_ibge,
    trim(demonstrativo) as demonstrativo,
    valor as receita
from {{ source('bronze', 'rreo') }}
where esfera in ('U', 'E', 'M')
  and anexo = 'RREO-Anexo 01'
  and cod_conta = 'ReceitasExcetoIntraOrcamentarias'
  and coluna = 'Até o Bimestre (c)'
