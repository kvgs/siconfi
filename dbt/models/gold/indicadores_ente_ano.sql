-- Indicadores por ente e ano: a tabela que alimenta o painel.
-- Junta população (entes_ano), receita (receitas), despesas com saúde e educação
-- e o IPCA, para os valores reais (a preços do último ano da série).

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
),

ipca as (
    -- Fator que leva o valor de cada ano para preços do último ano da série:
    -- fator = índice médio do último ano ÷ índice médio do ano.
    select
        ano,
        last_value(indice_medio) over (
            order by ano rows between unbounded preceding and unbounded following
        ) / indice_medio as fator_ipca
    from {{ ref('ipca_anual') }}
),

base as (
    select
        entes.ano,
        date(entes.ano, 1, 1) as data_ano,  -- o ano como data (1º de janeiro), para a linha do tempo
        entes.cod_ibge,
        entes.nome,
        entes.esfera,
        entes.uf,
        if(entes.esfera = 'U', null, concat('BR-', entes.uf)) as uf_iso,  -- ex.: BR-SP, para o mapa
        entes.regiao,
        entes.capital,
        entes.populacao,
        receitas.receita,
        despesas.despesa_saude,
        despesas.despesa_educacao,
        ipca.fator_ipca
    from {{ ref('entes_ano') }} as entes
    left join {{ ref('receitas') }} as receitas using (ano, cod_ibge)
    left join despesas using (ano, cod_ibge)
    left join ipca using (ano)
),

por_habitante_real as (
    -- Valores por habitante a preços do último ano: comparáveis entre anos do mesmo ente.
    select
        *,
        safe_divide(receita, populacao) * fator_ipca as rph,
        safe_divide(despesa_saude, populacao) * fator_ipca as sph,
        safe_divide(despesa_educacao, populacao) * fator_ipca as eph
    from base
),

medianas as (
    -- Mediana de cada ente em todos os anos. A mediana não é puxada pelo próprio erro.
    select
        *,
        percentile_cont(rph, 0.5) over (partition by cod_ibge) as rph_mediana,
        percentile_cont(sph, 0.5) over (partition by cod_ibge) as sph_mediana,
        percentile_cont(eph, 0.5) over (partition by cod_ibge) as eph_mediana
    from por_habitante_real
)

select
    * except (fator_ipca, rph, sph, eph, rph_mediana, sph_mediana, eph_mediana),

    -- Valor suspeito: mais de 3x acima ou abaixo da mediana do próprio ente (provável erro
    -- de digitação na fonte). O valor é MANTIDO; a marcação permite excluí-lo das análises.
    coalesce(rph > 3 * rph_mediana or rph < rph_mediana / 3, false) as receita_suspeita,
    coalesce(sph > 3 * sph_mediana or sph < sph_mediana / 3, false) as saude_suspeita,
    coalesce(eph > 3 * eph_mediana or eph < eph_mediana / 3, false) as educacao_suspeita,

    -- Valores correntes (como estão no relatório)
    safe_divide(receita, populacao) as receita_por_habitante,
    safe_divide(despesa_saude, populacao) as saude_por_habitante,
    safe_divide(despesa_educacao, populacao) as educacao_por_habitante,

    -- Fatia da receita total (aproximação: não é o índice constitucional)
    safe_divide(despesa_saude, receita) as pct_receita_saude,
    safe_divide(despesa_educacao, receita) as pct_receita_educacao,

    -- Valores reais, a preços do último ano da série (corrigidos pelo IPCA)
    fator_ipca,
    receita * fator_ipca as receita_real,
    despesa_saude * fator_ipca as despesa_saude_real,
    despesa_educacao * fator_ipca as despesa_educacao_real,
    safe_divide(receita, populacao) * fator_ipca as receita_por_habitante_real,
    safe_divide(despesa_saude, populacao) * fator_ipca as saude_por_habitante_real,
    safe_divide(despesa_educacao, populacao) * fator_ipca as educacao_por_habitante_real

from medianas
