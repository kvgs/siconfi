"""Carrega a camada bronze no BigQuery a partir dos arquivos do Cloud Storage.

Faz o mesmo que os comandos `bq load` da Etapa 4, em Python, para rodar no Airflow.
Cada carga SUBSTITUI a tabela inteira (WRITE_TRUNCATE): a bronze é sempre um espelho
exato do bucket, e rodar de novo não duplica nada.
Cargas a partir do Cloud Storage não são cobradas no BigQuery.
Requer a variável de ambiente GOOGLE_APPLICATION_CREDENTIALS apontando para a chave.
"""
from pathlib import Path

from google.cloud import bigquery

PROJETO = "siconfi-kvgs"
LOCAL = "us-central1"
BUCKET = "siconfi-kvgs-raw"
SCHEMAS = Path("bigquery/schemas")

TABELAS = [
    # (tabela, arquivos no bucket, schema, colunas de clustering)
    ("entes", f"gs://{BUCKET}/entes/data.ndjson.gz", "entes.json", None),
    ("rreo", f"gs://{BUCKET}/rreo/*", "rreo.json", ["exercicio", "anexo", "cod_ibge"]),
]


def main():
    client = bigquery.Client(project=PROJETO, location=LOCAL)
    for tabela, origem, schema, clustering in TABELAS:
        config = bigquery.LoadJobConfig(
            source_format=bigquery.SourceFormat.NEWLINE_DELIMITED_JSON,
            schema=client.schema_from_json(str(SCHEMAS / schema)),
            write_disposition=bigquery.WriteDisposition.WRITE_TRUNCATE,
            clustering_fields=clustering,
        )
        destino = f"{PROJETO}.bronze.{tabela}"
        job = client.load_table_from_uri(origem, destino, job_config=config)
        job.result()  # espera terminar; levanta erro se a carga falhar
        linhas = client.get_table(destino).num_rows
        print(f"{destino}: {linhas} linhas carregadas de {origem}")


if __name__ == "__main__":
    main()
