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
| 2 | Ingestão em Python | ✅ |
| 3 | Google Cloud (bucket, conta de serviço) | ✅ |
| 4 | BigQuery (bronze) | ✅ |
| 5 | dbt (silver e gold, com testes) | ✅ |
| 6 | Airflow em Docker | ⏳ |
| 7 | GitHub Actions | ⏳ |
| 8 | Painel no Looker Studio | ⏳ |

## Estrutura do repositório

```
ingestion/          scripts Python de coleta
  siconfi_api.py    cliente da API (sessão HTTP, limite de 1 req/s, paginação)
  ingest.py         baixa o RREO do escopo e salva o JSON bruto
  upload.py         converte para NDJSON compactado e envia ao Cloud Storage
bigquery/
  schemas/          schemas das tabelas bronze (tipos e descrições)
  validacao_bronze.sql  consultas de conferência da bronze
dbt/                projeto dbt (camadas silver e gold)
  models/silver/    dados limpos: entes_ano, receitas, despesas_saude_educacao
  models/gold/      indicadores_ente_ano (a tabela do painel)
  macros/           generate_schema_name (datasets chamados silver e gold)
  tests/            testes escritos à mão
airflow/dags/       DAGs do Airflow
docs/               imagens e notas
data/               dados baixados (fora do Git)
requirements.txt    dependências Python
```

## Fonte dos dados: o que a exploração mostrou

API pública: `https://apidatalake.tesouro.gov.br/ords/cdwhprd/siconfi/tt/`

- Limite de 1 requisição por segundo e até 5.000 itens por página.
- Paginação com `offset` e o campo `hasMore`. Os links de próxima página que a API devolve apontam para um endereço interno e não funcionam, então o offset é calculado pelo script.

### Onde está cada resposta

Todas as respostas vêm do **RREO** (Relatório Resumido da Execução Orçamentária), no **6º bimestre** (`nr_periodo=6`), que acumula o ano inteiro.

| Pergunta | Anexo | Filtro |
|---|---|---|
| Receita | Anexo 01 | `cod_conta = ReceitasExcetoIntraOrcamentarias`, coluna "Até o Bimestre (c)" |
| Saúde e educação | Anexo 02 (despesa por função) | `cod_conta = RREO2TotalDespesas`, coluna de liquidadas, terminada em "Até o Bimestre (d)", `conta` = Saúde / Educação |
| Por habitante | campo `populacao` do próprio RREO | população do ano de cada relatório |

**Por que despesa liquidada:** a liquidação acontece quando o serviço foi entregue. O valor empenhado ainda pode ser cancelado, então a liquidada mostra melhor o que foi de fato gasto.

**Por que o Anexo 02:** os anexos específicos de saúde e educação não estão disponíveis na API. O Anexo 02 traz a despesa por função de governo e serve para estados e municípios com o mesmo filtro.

### Problemas de qualidade encontrados

| Problema | Tratamento |
|---|---|
| População da União vem errada (8.569.324 habitantes) | usar a soma dos 27 estados no mesmo ano |
| Função e subfunção usam o mesmo `cod_conta` | separar na camada silver |
| Textos com espaços sobrando (ex.: `capital = "0  "`) | `TRIM` na camada silver |
| Municípios entregam o RREO **ou** o RREO Simplificado | a ingestão tenta um tipo e, se vier vazio, o outro (ver abaixo) |
| A coluna de despesa liquidada às vezes vem só como "Até o Bimestre (d)" (RN 2015, BA 2016) | filtrar pelo final do nome: `UPPER(coluna) LIKE '%ATÉ O BIMESTRE (D)'` |
| A API devolve relatórios de **consórcios** (esfera `C`) com o código IBGE do município-sede (3557105, de 2022 a 2025) | manter só `esfera IN ('U', 'E', 'M')`, para não somar o consórcio à prefeitura |
| 12 combinações município-ano sem saúde e/ou educação (lista na seção do dbt) | lacuna da fonte: o valor fica `NULL`, sem estimativa, e um teste do dbt lista as lacunas a cada execução |
| A população de 2024 em diante usa a base do Censo 2022, bem menor que as estimativas anteriores em muitas cidades | aviso no painel: a comparação por habitante entre 2023 e 2024 fica distorcida |
| `populacao` vem nula em ~10 mil linhas e o `valor` vem ora inteiro, ora decimal | schema explícito (`valor` como `NUMERIC`); tratamento na silver |

## Ingestão (Etapa 2)

O script baixa os Anexos 01 e 02 do RREO do 6º bimestre para 673 entes (União, 27 estados e 645 municípios de SP) e 11 anos (2015 a 2025): **14.806 arquivos**, cerca de 2,9 GB. Cada resposta é salva sem alteração, separada por ano e anexo:

```
data/raw/entes.json
data/raw/rreo/ano=2024/anexo=02/3507209.json
```

O formato `ano=AAAA/anexo=NN` (particionamento no estilo Hive) permite ao BigQuery ler o ano e o anexo pelo próprio caminho do arquivo.

### Decisões

| Decisão | Por quê |
|---|---|
| Pedir o RREO normal e, se vier vazio, o Simplificado | cada município entrega só um dos dois. Consultar o `/extrato_entregas` antes custaria uma chamada a mais para cada ente e ano (~7.400). O script também tenta primeiro o tipo que o ente usou no ano anterior |
| Salvar `[]` quando nenhum dos dois tipos tem dados | o "não entregou" fica registrado e não é pedido de novo |
| Pular arquivos que já existem | um processo de horas pode ser interrompido e retomado sem perder nada |
| Gravar num `.tmp` e depois renomear | uma interrupção no meio da gravação não deixa arquivo pela metade |
| Capturar erros e seguir | uma falha isolada não derruba o resto. O arquivo não é salvo, então é tentado de novo na rodada seguinte |
| Usar uma sessão HTTP (`requests.Session`) | ver abaixo |

### Diagnóstico de lentidão

Na primeira rodada, cada chamada passou a levar ~23 s, um valor quase constante. Medindo chamadas seguidas, a primeira levou 21,8 s e as seguintes menos de 1 s. A causa era o custo de **abrir uma conexão nova** a cada chamada: algum dos endereços da API não respondia, e o Windows esperava ~21 s antes de tentar outro. Com uma sessão HTTP, a conexão é aberta uma vez e reaproveitada. Assim, a estimativa de mais de 3 dias caiu para algumas horas.

### Resultado

| Tipo | Arquivos |
|---|---|
| RREO | 11.752 |
| RREO Simplificado | 2.677 |
| Vazio (não entregou) | 377 |

Os vazios equivalem a cerca de 190 combinações de ente e ano e se concentram no início do período: 80 entes em 2015, 67 em 2016, 38 em 2017 e quase nenhum a partir de 2018. Comparações 2015 × 2025 com municípios precisam levar isso em conta.

O RREO Simplificado usa os mesmos nomes de anexo e de `cod_conta` do RREO normal, então os mesmos filtros servem para os dois. Cada linha traz o tipo no campo `demonstrativo`.

## Google Cloud (Etapa 3)

| Recurso | Configuração | Por quê |
|---|---|---|
| Projeto `siconfi-kvgs` | separado dos demais projetos | custos e permissões isolados |
| Alerta de orçamento | R$ 5/mês, avisos em 50%, 90% e 100% | aviso por e-mail antes de qualquer gasto relevante |
| Bucket `gs://siconfi-kvgs-raw` | `us-central1`, classe Standard, acesso uniforme, bloqueio de acesso público, *soft delete* desligado | ficar no nível sempre gratuito do Cloud Storage (5 GB só em regiões dos EUA) e não pagar por arquivos apagados |
| Conta de serviço `siconfi-pipeline` | `storage.objectAdmin` só no bucket, `bigquery.dataEditor` e `bigquery.jobUser` no projeto | o pipeline não usa a conta pessoal e tem só as permissões de que precisa |
| Chave da conta de serviço | guardada fora do repositório, lida pela variável `GOOGLE_APPLICATION_CREDENTIALS` | nenhuma credencial no Git |

O limite de gastos do Google Cloud, que pausa serviços automaticamente, não cobre Cloud Storage nem BigQuery. Por isso a proteção de custo aqui é o alerta, somado a configurações que mantêm o uso dentro do nível gratuito.

### Envio para o Cloud Storage

Os 14.806 arquivos JSON (2,9 GB) viram **23 arquivos NDJSON compactados (89,6 MB)**: o cadastro de entes e um arquivo por ano e anexo.

```
gs://siconfi-kvgs-raw/entes/data.ndjson.gz
gs://siconfi-kvgs-raw/rreo/ano=2025/anexo=02/data.ndjson.gz
```

- **NDJSON** (um registro por linha) é o formato que o BigQuery carrega. O conteúdo de cada registro não muda.
- **Poucos arquivos grandes** em vez de milhares de pequenos: cada envio conta como uma operação no Cloud Storage, e o nível gratuito permite 5 mil por mês.
- **gzip** reduz o volume em cerca de 30 vezes.

## BigQuery (Etapa 4)

Dataset `siconfi-kvgs.bronze`, em `us-central1` (a mesma região do bucket, condição para carregar dados dele).

| Tabela | Linhas | Origem |
|---|---|---|
| `bronze.entes` | 5.598 | `gs://siconfi-kvgs-raw/entes/` |
| `bronze.rreo` | 7.115.994 | `gs://siconfi-kvgs-raw/rreo/*` (22 arquivos, carga em 16 s) |

- **Schema explícito** (`bigquery/schemas/`), com descrição de cada coluna: o `valor` vem às vezes como inteiro e às vezes como decimal, e a detecção automática poderia errar o tipo. `NUMERIC` é o tipo exato para dinheiro.
- **Sem particionamento pelo caminho** (`ano=/anexo=`): os registros já têm uma coluna `anexo`, e o BigQuery não aceita duas colunas com o mesmo nome. O ano e o anexo já vêm em cada linha.
- **Clustering** por `exercicio`, `anexo` e `cod_ibge`: as consultas que filtram por esses campos leem menos dados.

### Conferências

As consultas estão em `bigquery/validacao_bronze.sql`.

- O total de linhas bate com os arquivos enviados (7.115.994).
- O filtro de **receita** encontra todos os entes que têm Anexo 01, em todos os anos e esferas.
- O filtro de **saúde** encontra todos os estados e a União em todos os anos, depois do ajuste no nome da coluna. Nos municípios, ficam de fora só as lacunas da fonte (ver Etapa 5).

### Prévia: receita por habitante dos estados em 2024

Acre, Roraima e Amapá lideram, com cerca de R$ 13,5 mil por habitante. São Paulo, com a maior receita absoluta (R$ 354 bilhões), fica em 10º. A receita do RREO inclui as **transferências da União** (como o FPE, que favorece estados menos populosos), por isso o painel fala em "receita por habitante", e não em "arrecadação". Separar receita própria de transferências é um candidato a indicador na camada gold.

## dbt (Etapa 5)

Projeto em `dbt/`, com dbt Core 1.12 e o adaptador BigQuery. A conexão (`profiles.yml`) fica fora do repositório, em `~/.dbt/`. Ela usa a conta de serviço via `GOOGLE_APPLICATION_CREDENTIALS` e tem uma trava de custo, `maximum_bytes_billed` de 5 GB por consulta.

```
bronze.rreo ─┬─► silver.receitas ────────────────┐
             ├─► silver.despesas_saude_educacao ─┼─► gold.indicadores_ente_ano
bronze.entes ┴─► silver.entes_ano ───────────────┘
```

### Silver: as regras da exploração aplicadas

| Modelo | Linhas | Regras |
|---|---|---|
| `entes_ano` | 7,2 mil | um registro por ente e ano; população do RREO; **população da União = soma dos 27 estados**; nome, região e capital do cadastro com `TRIM` |
| `receitas` | 7,2 mil | Anexo 01, `ReceitasExcetoIntraOrcamentarias`, coluna "Até o Bimestre (c)" |
| `despesas_saude_educacao` | 14,4 mil | Anexo 02, `RREO2TotalDespesas`, funções Saúde e Educação, coluna `LIKE '%ATÉ O BIMESTRE (D)'` |

Todos descartam a esfera `C` (consórcios).

### Gold: `indicadores_ente_ano`

Uma linha por ente e ano: população, receita, despesa com saúde e com educação, e os indicadores `receita_por_habitante`, `saude_por_habitante`, `educacao_por_habitante`, `pct_receita_saude` e `pct_receita_educacao`. As despesas, que na silver ficam em linhas, viram colunas (*pivot*). O `left join` a partir de `entes_ano` mantém todo ente e ano, mesmo quando falta algum valor.

Cuidados de interpretação:
- **Valores correntes**, sem correção pela inflação.
- O **percentual da receita** é uma aproximação. Não é o índice constitucional de saúde e educação, que usa outra base de cálculo.
- **Mudança de base da população em 2024:** em Jaú, a população passa de 153.463 (2023) para 132.351 (2024). O gasto com saúde subiu 23%, mas o gasto por habitante "subiu" 43%. Para comparar 2023 com 2024, vale olhar os valores totais.

### Testes

`dbt build` constrói cada camada e só segue para a próxima se os testes passarem: **23 testes passam e 1 aviso**.

| Teste | Gravidade | Protege contra |
|---|---|---|
| `not_null` em chaves, população e receita | erro | nulos somados em silêncio (ex.: a soma dos estados ficaria menor) |
| `accepted_values` em `esfera` (U, E, M) e `funcao` | erro | consórcios ou outras funções entrando nos números |
| `um_registro_por_ente_ano` | erro | duplicatas que dobrariam valores |
| `vinte_e_sete_estados_por_ano` | erro | estado faltando em algum ano |
| `uniao_e_estados_completos` | erro | quebra nos filtros, como o nome curto da coluna em RN 2015 e BA 2016 |
| `municipios_sem_saude_ou_educacao` | aviso | lista as lacunas da fonte, para que lacunas novas não passem despercebidas |

As 12 lacunas atuais, todas da fonte:

| Situação | Casos | Saúde | Educação |
|---|---|---|---|
| Entregou o Anexo 01, mas não o Anexo 02 | Itaí, Presidente Epitácio e Socorro (2015); Arapeí e Santo Anastácio (2016) | vazia | vazia |
| Anexo 02 incompleto ou sem a coluna de liquidadas | Jaú 2015, Carapicuíba 2016 e 2020, Cristais Paulista 2018, Santa Cruz da Esperança 2020 | vazia | vazia |
| Anexo 02 sem a função Saúde | São Joaquim da Barra 2020 e 2021 | vazia | presente |

### dbt State desativado

A instalação inicial trouxe por engano uma versão beta do dbt, que incluía o pacote `dbt-state`. Esse pacote liga um serviço em nuvem da dbt Labs, que exige conta e pode ser cobrado, e ele pula modelos que considera inalterados. O pacote foi removido, e o projeto roda só com o BigQuery. As versões estáveis estão fixadas no `requirements.txt`.

## Como executar

Requer Python 3.12.

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt

python ingestion/ingest.py --teste   # 3 entes e 2 anos, para conferir
python ingestion/ingest.py           # escopo completo (algumas horas)

# Google Cloud: chave da conta de serviço fora do repositório
$env:GOOGLE_APPLICATION_CREDENTIALS = "$HOME\.gcp\siconfi-pipeline.json"
python ingestion/upload.py           # envia data/raw ao bucket

# BigQuery: camada bronze
bq --location=us-central1 mk --dataset siconfi-kvgs:bronze
bq load --source_format=NEWLINE_DELIMITED_JSON siconfi-kvgs:bronze.entes gs://siconfi-kvgs-raw/entes/data.ndjson.gz bigquery/schemas/entes.json
bq load --source_format=NEWLINE_DELIMITED_JSON --clustering_fields=exercicio,anexo,cod_ibge siconfi-kvgs:bronze.rreo "gs://siconfi-kvgs-raw/rreo/*" bigquery/schemas/rreo.json

# dbt: silver, gold e testes (requer ~/.dbt/profiles.yml com o profile "siconfi")
dbt debug --project-dir dbt
dbt build --project-dir dbt
```

As próximas etapas serão documentadas ao serem concluídas.