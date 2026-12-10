-- Falha se algum ano da gold ficar sem o fator do IPCA (valor real nulo).

select distinct ano
from {{ ref('indicadores_ente_ano') }}
where receita is not null
  and receita_real is null
