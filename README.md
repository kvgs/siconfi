# Finanças públicas do Brasil com dados do Siconfi

Pipeline de engenharia de dados que coleta relatórios fiscais do Tesouro Nacional (Siconfi) e responde, em um painel:

1. Quanto cada estado arrecada por habitante?
2. Quanto vai para saúde e educação?
3. Como isso mudou de 2015 a 2025?

**Escopo:** União, 27 estados e municípios de São Paulo, de 2015 a 2025.

## Arquitetura

```
API Siconfi → Python → Cloud Storage (bruto) → BigQuery → dbt (bronze, silver, gold) → Looker Studio
```

Orquestração com Airflow (Docker) e testes do dbt no GitHub Actions.

## Status

| Etapa | Descrição | Status |
|---|---|---|
| 0 | Exploração da API | ✅ |
| 1 | Repositório | ✅ |
| 2 | Ingestão em Python | ⏳ |
| 3 | Google Cloud (bucket, conta de serviço) | ⏳ |
| 4 | BigQuery (bronze) | ⏳ |
| 5 | dbt (silver e gold, com testes) | ⏳ |
| 6 | Airflow em Docker | ⏳ |
| 7 | GitHub Actions | ⏳ |
| 8 | Painel no Looker Studio | ⏳ |

## Estrutura do repositório

```
ingestion/      scripts Python de coleta
airflow/dags/   DAGs do Airflow
docs/           imagens e notas
```

## Fonte dos dados: o que a exploração mostrou

API pública: `https://apidatalake.tesouro.gov.br/ords/cdwhprd/siconfi/tt/`

- Limite de 1 requisição por segundo e até 5.000 itens por página.
- Paginação com `offset` e o campo `hasMore`. Os links de próxima página que a API devolve apontam para um endereço interno e não funcionam, então o offset é calculado pelo script.

### Onde está cada resposta

Todas as respostas vêm do **RREO** (Relatório Resumido da Execução Orçamentária), no **6º bimestre** (`nr_periodo=6`), que acumula o ano inteiro.

| Pergunta | Anexo | Filtro |
|---|---|---|
| Arrecadação | Anexo 01 | `cod_conta = ReceitasExcetoIntraOrcamentarias`, coluna "Até o Bimestre (c)" |
| Saúde e educação | Anexo 02 (despesa por função) | `cod_conta = RREO2TotalDespesas`, coluna "DESPESAS LIQUIDADAS ATÉ O BIMESTRE (d)", `conta` = Saúde / Educação |
| Por habitante | campo `populacao` do próprio RREO | população do ano de cada relatório |

**Por que despesa liquidada:** a liquidação acontece quando o serviço foi entregue. O valor empenhado ainda pode ser cancelado, então a liquidada mostra melhor o que foi de fato gasto.

**Por que o Anexo 02:** os anexos específicos de saúde e educação não estão disponíveis na API. O Anexo 02 traz a despesa por função de governo e serve para estados e municípios com o mesmo filtro.

### Problemas de qualidade encontrados

| Problema | Tratamento |
|---|---|
| População da União vem errada (8.569.324 habitantes) | usar a soma dos 27 estados no mesmo ano |
| Função e subfunção usam o mesmo `cod_conta` | separar na camada silver |
| Textos com espaços sobrando (ex.: `capital = "0  "`) | `TRIM` na camada silver |
| Municípios entregam o RREO **ou** o RREO Simplificado | consultar o endpoint `/extrato_entregas` para saber qual pedir (a validar na Etapa 2) |

## Como executar

Em construção: será documentado ao fim de cada etapa.