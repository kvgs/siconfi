-- Indicadores por ente e ano: a tabela que alimenta o painel.
-- Junta população (entes_ano), receita (receitas) e despesas com saúde e educação.

with despesas as (
    -- Pivota: de duas linhas (Saúde, Educação) para duas colunas.
    -- Se a fonte não trouxe o valor (lacuna), a coluna fica nula.
    select
        ano,
        cod_ibge,
        max(if(funcao = 'Saúde', despesa_liquidada, null)) as despesa_saude,
        max(if(funcao = 'Educação', despesa_liquidada, null)) as despesa_educacao
    from {{ ref('despesas_saude_educacao') }}
    group by ano, cod_ibge
)

select
    entes.ano,
    entes.cod_ibge,
    entes.nome,
    entes.esfera,
    entes.uf,
    entes.regiao,
    entes.capital,
    entes.populacao,

    receitas.receita,
    despesas.despesa_saude,
    despesas.despesa_educacao,

    -- Pergunta 1: receita por habitante
    safe_divide(receitas.receita, entes.populacao) as receita_por_habitante,

    -- Pergunta 2: gasto por habitante e fatia da receita total
    -- (aproximação: não é o índice constitucional, que usa outra base de cálculo)
    safe_divide(despesas.despesa_saude, entes.populacao) as saude_por_habitante,
    safe_divide(despesas.despesa_educacao, entes.populacao) as educacao_por_habitante,
    safe_divide(despesas.despesa_saude, receitas.receita) as pct_receita_saude,
    safe_divide(despesas.despesa_educacao, receitas.receita) as pct_receita_educacao

from {{ ref('entes_ano') }} as entes
left join {{ ref('receitas') }} as receitas using (ano, cod_ibge)
left join despesas using (ano, cod_ibge)
