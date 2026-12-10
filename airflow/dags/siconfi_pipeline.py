"""Pipeline completo do Siconfi: da API ao painel.

    ingestao ─► upload ─► carga_bronze ─┐
                                        ├─► dbt_build
    ipca ───────────────────────────────┘

Roda todo mês: o RREO do 6º bimestre de um ano sai até o fim de janeiro do ano seguinte,
e há entes que entregam com atraso. A ingestão só baixa o que é novo (mais os vazios dos
dois últimos anos); o resto do pipeline refaz bronze, silver e gold por inteiro.
"""
from datetime import datetime, timedelta

from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import DAG

PROJETO = "/opt/siconfi"  # o repositório, montado no container
DBT = "/home/airflow/dbt-venv/bin/dbt"

with DAG(
    dag_id="siconfi_pipeline",
    description="API do Siconfi -> Cloud Storage -> BigQuery (bronze) -> dbt (silver, gold)",
    start_date=datetime(2026, 12, 1),
    schedule="0 6 5 * *",  # dia 5 de cada mês, às 6h (horário de Brasília)
    catchup=False,         # não "recupera" os meses anteriores à criação da DAG
    max_active_runs=1,     # nunca duas execuções ao mesmo tempo
    default_args={
        "retries": 2,                          # falha de rede ou API fora do ar: tenta de novo
        "retry_delay": timedelta(minutes=10),
    },
    tags=["siconfi"],
) as dag:
    ingestao = BashOperator(
        task_id="ingestao",
        bash_command="python ingestion/ingest.py --revisar-vazios 2",
        cwd=PROJETO,
        execution_timeout=timedelta(hours=6),  # a carga completa, do zero, leva algumas horas
    )

    upload = BashOperator(
        task_id="upload",
        bash_command="python ingestion/upload.py",
        cwd=PROJETO,
    )

    carga_bronze = BashOperator(
        task_id="carga_bronze",
        bash_command="python ingestion/load_bronze.py",
        cwd=PROJETO,
    )

    ipca = BashOperator(
        task_id="ipca",
        bash_command="python ingestion/ipca.py",
        cwd=PROJETO,
    )

    dbt_build = BashOperator(
        task_id="dbt_build",
        bash_command=f"{DBT} build --project-dir dbt --profiles-dir airflow/dbt_profiles",
        cwd=PROJETO,
        retries=0,  # teste reprovado não se resolve tentando de novo: precisa de alguém olhar
    )

    ingestao >> upload >> carga_bronze >> dbt_build
    ipca >> dbt_build
