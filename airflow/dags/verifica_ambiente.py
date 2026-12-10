"""DAG de verificação: confere se o container tem o que o pipeline precisa.

Roda à mão (sem agendamento). Se as três tarefas ficarem verdes, o ambiente está pronto.
"""
from datetime import datetime

from airflow.providers.standard.operators.bash import BashOperator
from airflow.sdk import DAG

with DAG(
    dag_id="verifica_ambiente",
    start_date=datetime(2026, 1, 1),
    schedule=None,
    catchup=False,
    tags=["siconfi", "teste"],
) as dag:
    # 1. O repositório está montado e a chave está visível (só o nome, nunca o conteúdo)
    arquivos = BashOperator(
        task_id="arquivos",
        bash_command="ls /opt/siconfi && ls -l /opt/airflow/secrets/",
    )

    # 2. As bibliotecas dos scripts de ingestão importam
    bibliotecas = BashOperator(
        task_id="bibliotecas",
        bash_command='python -c "import requests, google.cloud.storage, google.cloud.bigquery; print(\'ok\')"',
    )

    # 3. O dbt conecta no BigQuery com a credencial do container
    dbt_debug = BashOperator(
        task_id="dbt_debug",
        bash_command=(
            "cd /opt/siconfi && /home/airflow/dbt-venv/bin/dbt debug "
            "--project-dir dbt --profiles-dir airflow/dbt_profiles"
        ),
    )

    arquivos >> bibliotecas >> dbt_debug
