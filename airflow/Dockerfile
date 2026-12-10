# Imagem do Airflow com o que o pipeline precisa.
FROM apache/airflow:3.4.0

# Bibliotecas dos scripts de ingestão, no ambiente do Airflow.
# O apache-airflow vai fixado na versão da imagem, para o pip não trocá-lo.
RUN pip install --no-cache-dir \
    "apache-airflow==3.4.0" \
    requests==2.34.2 \
    google-cloud-storage==3.18.0 \
    google-cloud-bigquery==3.47.1

# O dbt num ambiente Python separado: as dependências dele não se misturam
# com as do Airflow (evita conflitos de versão entre os dois).
RUN python -m venv /home/airflow/dbt-venv \
 && /home/airflow/dbt-venv/bin/pip install --no-cache-dir \
    dbt-core==1.12.8 \
    dbt-bigquery==1.12.5
