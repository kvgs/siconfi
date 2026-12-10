# Finanças públicas do Brasil com dados do Siconfi

[![dbt](https://github.com/kvgs/siconfi/actions/workflows/dbt.yml/badge.svg)](https://github.com/kvgs/siconfi/actions/workflows/dbt.yml)

Pipeline de engenharia de dados que coleta relatórios fiscais do Tesouro Nacional (Siconfi) e responde, em um painel:

1. Quanto cada estado arrecada por habitante?
2. Quanto vai para saúde e educação?
3. Como isso mudou de 2015 a 2025?

**Escopo:** União, 27 estados e municípios de São Paulo, de 2015 a 2025.

**Painel público:** [abrir no Data Studio](https://datastudio.google.com/reporting/e558b1a6-2a49-4723-8e86-c9222878e2de/page/rhDFG)

![Página de visão geral do painel](docs/dashboard.png)

## Arquitetura

```
API Siconfi → Python → Cloud Storage (bruto) → BigQuery → dbt (bronze, silver, gold) → Data Studio (antigo Looker Studio)
```

O IPCA (IBGE) entra como *seed* do dbt para corrigir os valores pela inflação.

Testes do dbt no GitHub Actions, a cada pull request. Orquestração mensal com Airflow 3 (Docker).

## Status

| Etapa | Descrição | Status |
|---|---|---|
| 0 | Exploração da API | ✅ |
| 1 | Repositório | ✅ |
| 2 | Ingestão em Python | ✅ |
| 3 | Google Cloud (bucket, conta de serviço) | ✅ |
| 4 | BigQuery (bronze) | ✅ |
| 5 | dbt (silver e gold, com testes) | ✅ |
| 6 | Airflow em Docker | ✅ |
| 7 | GitHub Actions | ✅ |
| 8 | Painel no Data Studio | ✅ |

## Estrutura do repositório

```
ingestion/          scripts Python de coleta
  siconfi_api.py    cliente da API (sessão HTTP, limite de 1 req/s, paginação)
  ingest.py         baixa o RREO do escopo e salva o JSON bruto
  upload.py         converte para NDJSON compactado e envia ao Cloud Storage
  ipca.py           baixa o IPCA do IBGE e grava a média anual como seed do dbt
  load_bronze.py    carrega a bronze no BigQuery a partir do bucket
bigquery/
  schemas/          schemas das tabelas bronze (tipos e descrições)
  validacao_bronze.sql  consultas de conferência da bronze
dbt/                projeto dbt (camadas silver e gold)
  ci/profiles.yml   conexão usada no GitHub Actions (sem segredo)
  models/silver/    dados limpos: entes_ano, receitas, despesas_saude_educacao
  models/gold/      indicadores_ente_ano e referencias_ano (as tabelas do painel)
  seeds/            ipca_anual.csv (índice médio de cada ano)
  macros/           generate_schema_name (datasets chamados silver e gold)
  tests/            testes escritos à mão
airflow/            orquestração (Airflow 3 em Docker)
  Dockerfile        imagem com as bibliotecas da ingestão e o dbt
  docker-compose.yml  postgres, api-server, scheduler, dag-processor
  dags/             siconfi_pipeline (mensal) e verifica_ambiente (teste)
  dbt_profiles/     conexão do dbt de produção (sem segredo)
  .env.example      modelo das configurações locais (o .env fica fora do Git)
.github/workflows/  dbt.yml: CI do dbt
docs/               imagens (print do painel)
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
| Valores digitados errados na fonte: em Itaporanga, a saúde salta de R$ 21 mi (2023) para R$ 315 mi (2025), quase 4 vezes a receita da cidade | regra automática no dbt: o valor é **mantido** e marcado como suspeito; fica fora dos gráficos e das médias (ver Etapa 5) |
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
bronze.entes ┴─► silver.entes_ano ───────────────┤
IBGE (IPCA) ─► seed ipca_anual ──────────────────┘
                                   gold.indicadores_ente_ano ─► gold.referencias_ano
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

Também traz `data_ano` (o ano como data, para linhas do tempo) e `uf_iso` (ex.: `BR-SP`, para o mapa).

Cuidados de interpretação:
- O **percentual da receita** é uma aproximação. Não é o índice constitucional de saúde e educação, que usa outra base de cálculo.
- **Mudança de base da população em 2024:** em Jaú, a população passa de 153.463 (2023) para 132.351 (2024). O gasto com saúde subiu 23%, mas o gasto por habitante "subiu" 43%. Para comparar 2023 com 2024, vale olhar os valores totais.

### Valores reais (IPCA)

Os valores nominais de 2015 e de 2025 não são comparáveis: os preços subiram cerca de 69% no período. A gold traz também as colunas `_real`, a preços de 2025:

```
valor real = valor nominal × (IPCA médio de 2025 ÷ IPCA médio do ano)
```

- O IPCA vem da API do IBGE (SIDRA, tabela 1737, variável 2266), baixado por `ingestion/ipca.py`.
- Usa-se a **média dos 12 meses**, e não o índice de dezembro, porque a receita e a despesa do RREO se acumulam ao longo do ano.
- Com 11 linhas, o índice entra como **seed** do dbt: fica versionado no Git, e qualquer pessoa vê qual inflação foi usada.

Exemplo: a receita por habitante do estado de SP foi de cerca de R$ 4,4 mil em 2015 e de R$ 7,8 mil em 2025. Parece um aumento de 77%, mas em R$ de 2025 o valor de 2015 equivale a R$ 7,4 mil: o crescimento real foi de cerca de 5%.

### Gold: `referencias_ano`

Valores de referência por ano: **Brasil** (os 27 estados), **cada região** e o **conjunto dos municípios de SP**. São médias **ponderadas** (soma dos valores ÷ soma das populações). A média simples daria a Roraima, com 700 mil habitantes, o mesmo peso de São Paulo, com 46 milhões. Cada indicador usa só os entes que têm aquele valor válido, e a população desses mesmos entes.

### Valores suspeitos

Ao montar o painel, um município de 14 mil habitantes apareceu com R$ 22 mil por habitante em saúde, cerca de 10 vezes o normal. A série de Itaporanga mostra o erro: a saúde fica entre R$ 16 mi e R$ 24 mi em quase todos os anos, mas salta para R$ 170 mi em 2022 e R$ 315 mi em 2025.

Em vez de corrigir à mão, uma regra marca esses casos:

> Um valor é **suspeito** quando o valor por habitante, em R$ de 2025, fica mais de **3 vezes acima ou abaixo da mediana do próprio ente** em toda a série.

- **Por habitante e corrigido pela inflação:** o crescimento da população e dos preços não dispara falsos alarmes.
- **Mediana, e não média:** a média seria puxada pelo próprio erro.
- **3 vezes:** em 10 anos, inflação e crescimento real não chegam a esse fator; um erro de digitação, sim.

O valor original é **mantido**, e as colunas `receita_suspeita`, `saude_suspeita` e `educacao_suspeita` permitem excluí-lo. As referências e os gráficos do painel deixam esses valores de fora, e a tabela de municípios os mostra com ⚠. A regra marca hoje **25 registros** de municípios, e nenhum de estados ou da União. Quando as três colunas são marcadas no mesmo ano (Fernão e Itapirapuã Paulista, em 2015), o erro provável está na **população**, que divide os três valores.

Uma regra mais simples, "saúde + educação maior que a receita", pegava 36 casos. Parte deles era ambígua: gasto um pouco acima da receita pode vir de sobra de caixa de anos anteriores. Ela também não via casos como o de Embu das Artes 2015, em que o valor foge do padrão sem passar da receita.

### Testes

`dbt build` carrega o seed, constrói cada camada e só segue para a próxima se os testes passarem. Hoje, todos passam, com 2 avisos: as lacunas e os valores suspeitos.

| Teste | Gravidade | Protege contra |
|---|---|---|
| `not_null` em chaves, população e receita | erro | nulos somados em silêncio (ex.: a soma dos estados ficaria menor) |
| `accepted_values` em `esfera` (U, E, M) e `funcao` | erro | consórcios ou outras funções entrando nos números |
| `um_registro_por_ente_ano` | erro | duplicatas que dobrariam valores |
| `vinte_e_sete_estados_por_ano` | erro | estado faltando em algum ano |
| `uniao_e_estados_completos` | erro | quebra nos filtros, como o nome curto da coluna em RN 2015 e BA 2016 |
| `municipios_sem_saude_ou_educacao` | aviso | lista as lacunas da fonte, para que lacunas novas não passem despercebidas |
| `ipca_anual`: ano único, 12 meses por ano | erro | inflação calculada com um ano incompleto |
| `ipca_cobre_todos_os_anos` | erro | ano sem fator de correção (valores reais nulos) |
| `referencias_somam_27_estados` | erro | estado faltando ou contado duas vezes no Brasil e nas regiões |
| `valores_suspeitos` | aviso | lista os valores marcados, para acompanhar casos novos a cada carga |

As 12 lacunas atuais, todas da fonte:

| Situação | Casos | Saúde | Educação |
|---|---|---|---|
| Entregou o Anexo 01, mas não o Anexo 02 | Itaí, Presidente Epitácio e Socorro (2015); Arapeí e Santo Anastácio (2016) | vazia | vazia |
| Anexo 02 incompleto ou sem a coluna de liquidadas | Jaú 2015, Carapicuíba 2016 e 2020, Cristais Paulista 2018, Santa Cruz da Esperança 2020 | vazia | vazia |
| Anexo 02 sem a função Saúde | São Joaquim da Barra 2020 e 2021 | vazia | presente |

### dbt State desativado

A instalação inicial trouxe por engano uma versão beta do dbt, que incluía o pacote `dbt-state`. Esse pacote liga um serviço em nuvem da dbt Labs, que exige conta e pode ser cobrado, e ele pula modelos que considera inalterados. O pacote foi removido, e o projeto roda só com o BigQuery. As versões estáveis estão fixadas no `requirements.txt`.

## Orquestração com Airflow (Etapa 6)

O pipeline roda sozinho, todo **dia 5 de cada mês, às 6h**, no Airflow 3.4 em Docker:

```
ingestao ─► upload ─► carga_bronze ─┐
                                    ├─► dbt_build
ipca ───────────────────────────────┘
```

| Tarefa | O que faz |
|---|---|
| `ingestao` | `ingest.py --revisar-vazios 2`: baixa só o que é novo, até o último ano completo, e pede de novo os relatórios vazios dos dois últimos anos (entregas atrasadas) |
| `upload` | junta os JSON em NDJSON compactado e envia ao bucket |
| `carga_bronze` | `load_bronze.py`: substitui as tabelas da bronze pelo conteúdo do bucket (`WRITE_TRUNCATE`), então rodar de novo não duplica nada |
| `ipca` | atualiza o seed, só com anos de 12 meses publicados |
| `dbt_build` | refaz silver e gold e roda os testes (target `prod`) |

**Por que mensal:** o RREO do 6º bimestre de um ano sai até o fim de janeiro do ano seguinte, e há entes que entregam com atraso. Em 2027, o pipeline passa a baixar 2026 sozinho, porque os anos são calculados a partir da data atual.

| Decisão | Por quê |
|---|---|
| LocalExecutor, 4 serviços | a configuração oficial usa Celery, Redis e workers, pesada demais para um notebook. Aqui as tarefas rodam no próprio scheduler |
| dbt num ambiente Python separado dentro da imagem | as dependências do dbt e do Airflow não entram em conflito |
| Chave do Google montada só como leitura (`:ro`) | ela não entra na imagem nem no Git; o caminho fica no `airflow/.env` |
| Interface só em `127.0.0.1:8080` | ninguém da rede local acessa |
| 2 novas tentativas, com 10 min de intervalo | falha de rede ou API fora do ar costuma passar sozinha |
| `dbt_build` sem novas tentativas | teste reprovado não se resolve tentando de novo |
| `catchup=False` e `max_active_runs=1` | não recupera meses passados e nunca roda duas vezes ao mesmo tempo |
| Ano incompleto do IPCA fica de fora | se o pipeline rodar antes de sair o índice de dezembro, o teste `ipca_cobre_todos_os_anos` falha e avisa, em vez de corrigir com uma média de 11 meses |

Primeira execução agendada (5/12/2026): as 5 tarefas passaram, em 11 minutos.

## Integração contínua (Etapa 7)

A cada pull request, e a cada mudança em `dbt/` na `main`, o GitHub Actions roda o `dbt build` completo no BigQuery: modelos e testes. Um ❌ **bloqueia o merge**.

```
GitHub Actions ──token OIDC──► Workload Identity Federation ──► conta siconfi-ci ──► dbt build --target ci
                (assinado       (aceita só o repositório         (lê a bronze, escreve
                 pelo GitHub)    kvgs/siconfi)                    só em ci_silver e ci_gold)
```

| Decisão | Por quê |
|---|---|
| **Sem chave de conta de serviço** (Workload Identity Federation) | o GitHub prova a origem com um token assinado e recebe uma credencial que vale cerca de 1 hora. Não existe chave para vazar, nem para guardar nos Secrets |
| Regra do provider: `assertion.repository == 'kvgs/siconfi'` | o mesmo workflow copiado para outro repositório não recebe acesso |
| Conta `siconfi-ci` com o mínimo de permissão | `jobUser` no projeto, `dataViewer` só na `bronze`, `dataEditor` só em `ci_silver` e `ci_gold`. Ela não consegue alterar nem apagar as tabelas do painel |
| Target `ci` com prefixo `ci_` (macro `generate_schema_name`) | o CI testa em datasets separados; os modelos não mudam |
| Tabelas do CI expiram em 7 dias | não acumulam armazenamento |
| `profiles.yml` do CI versionado (`dbt/ci/`) | ele não tem segredo: `method: oauth` usa a credencial temporária do ambiente |
| Regra `proteger-main` | a `main` só recebe mudanças por pull request com o check `dbt-build` verde. Sem *force push* e sem exclusão |

Custo: cada execução lê cerca de 1,6 GB da bronze, dentro do 1 TB gratuito mensal do BigQuery.

Testado de propósito: um PR que exigia 28 estados por ano falhou em `vinte_e_sete_estados_por_ano` (11 linhas, uma por ano) e ficou bloqueado.

## Painel (Etapa 8)

[Painel público no Data Studio](https://datastudio.google.com/reporting/e558b1a6-2a49-4723-8e86-c9222878e2de/page/rhDFG), lido direto das tabelas da gold.

| Página | Conteúdo |
|---|---|
| Visão geral | indicadores do Brasil, totais da União, mapa e ranking da receita por habitante |
| Saúde e educação | rankings dos estados e tabela por região |
| Evolução | 2015 a 2025 em R$ de 2025, regiões e a comparação nominal × real |
| Municípios de SP | tabela com busca e alerta de valor suspeito, e a dispersão gasto × tamanho da cidade |
| Metodologia | fontes, definições e limitações |

Decisões de apresentação:
- Títulos que dizem a conclusão, e uma cor fixa por tema: receita azul, saúde verde, educação laranja.
- A média do Brasil vem de `referencias_ano` (ponderada), nunca da média simples dos estados.
- **Sem linhas de 12% e 25%:** os mínimos constitucionais de saúde e educação usam outra base de cálculo. Compará-los ao percentual da receita total seria enganoso.
- A receita da União inclui operações de crédito (emissão de dívida), e o painel avisa isso. Em 2025, foram R$ 712 bilhões dos R$ 3,9 trilhões, cerca de 18%. O refinanciamento da dívida (R$ 1,75 trilhão) fica em outra linha do RREO e não entra nessa receita.
- Custo: as tabelas da gold têm cerca de 1 MB, e o Data Studio guarda as consultas em cache. O uso fica dentro do 1 TB gratuito mensal do BigQuery.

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

# BigQuery: camada bronze (ou: python ingestion/load_bronze.py, que substitui as tabelas)
bq --location=us-central1 mk --dataset siconfi-kvgs:bronze
bq load --source_format=NEWLINE_DELIMITED_JSON siconfi-kvgs:bronze.entes gs://siconfi-kvgs-raw/entes/data.ndjson.gz bigquery/schemas/entes.json
bq load --source_format=NEWLINE_DELIMITED_JSON --clustering_fields=exercicio,anexo,cod_ibge siconfi-kvgs:bronze.rreo "gs://siconfi-kvgs-raw/rreo/*" bigquery/schemas/rreo.json

# IPCA: gera dbt/seeds/ipca_anual.csv
python ingestion/ipca.py

# dbt: seed, silver, gold e testes (requer ~/.dbt/profiles.yml com o profile "siconfi")
dbt debug --project-dir dbt
dbt build --project-dir dbt

# o mesmo build do CI, gravando em ci_silver / ci_gold
dbt build --project-dir dbt --profiles-dir dbt/ci
```

### Airflow (requer Docker Desktop)

```powershell
cd airflow
copy .env.example .env      # preencha: caminho da chave, senha da interface, FERNET_KEY e JWT_SECRET
docker compose up -d --build
# interface em http://localhost:8080; para desligar: docker compose down
```