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
| 3 | Google Cloud (bucket, conta de serviço) | ⏳ |
| 4 | BigQuery (bronze) | ⏳ |
| 5 | dbt (silver e gold, com testes) | ⏳ |
| 6 | Airflow em Docker | ⏳ |
| 7 | GitHub Actions | ⏳ |
| 8 | Painel no Looker Studio | ⏳ |

## Estrutura do repositório

```
ingestion/          scripts Python de coleta
  siconfi_api.py    cliente da API (sessão HTTP, limite de 1 req/s, paginação)
  ingest.py         baixa o RREO do escopo e salva o JSON bruto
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
| Municípios entregam o RREO **ou** o RREO Simplificado | a ingestão tenta um tipo e, se vier vazio, o outro (ver abaixo) |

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

## Como executar

Requer Python 3.12.

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt

python ingestion/ingest.py --teste   # 3 entes e 2 anos, para conferir
python ingestion/ingest.py           # escopo completo (algumas horas)
```

As próximas etapas serão documentadas ao serem concluídas.