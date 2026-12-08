-- Despesa liquidada no ano com as funções Saúde e Educação, por ente.
-- Fonte: RREO Anexo 02, tabela exceto intraorçamentária (cod_conta RREO2TotalDespesas).
-- A coluna de liquidadas às vezes vem só como "Até o Bimestre (d)" (ex.: RN 2015, BA 2016),
-- por isso o filtro usa o final do nome.

select
    exercicio as ano,
    cod_ibge,
    trim(conta) as funcao,
    valor as despesa_liquidada
from {{ source('bronze', 'rreo') }}
where esfera in ('U', 'E', 'M')
  and anexo = 'RREO-Anexo 02'
  and cod_conta = 'RREO2TotalDespesas'
  and trim(conta) in ('Saúde', 'Educação')
  and upper(coluna) like '%ATÉ O BIMESTRE (D)'
