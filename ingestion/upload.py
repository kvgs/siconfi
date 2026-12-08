"""Envia os dados brutos de data/raw para o Cloud Storage.

Cada pasta ano=AAAA/anexo=NN vira um único arquivo NDJSON compactado (gzip),
o formato que o BigQuery carrega. O conteúdo de cada registro não muda.
Requer a variável de ambiente GOOGLE_APPLICATION_CREDENTIALS apontando para a chave.
"""
import gzip
import json
from pathlib import Path

from google.cloud import storage

RAW_DIR = Path("data/raw")
STAGING_DIR = Path("data/staging")
BUCKET = "siconfi-kvgs-raw"
FILE_NAME = "data.ndjson.gz"


def to_ndjson_gz(json_files, out_path):
    """Junta arquivos JSON (cada um com uma lista de registros) num único NDJSON compactado."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    rows = 0
    with gzip.open(out_path, "wt", encoding="utf-8") as out:
        for json_file in json_files:
            with open(json_file, encoding="utf-8") as f:
                for record in json.load(f):
                    out.write(json.dumps(record, ensure_ascii=False) + "\n")
                    rows += 1
    return rows


def upload(bucket, local_path, destination):
    """Envia um arquivo local para o bucket."""
    blob = bucket.blob(destination)
    blob.upload_from_filename(str(local_path), timeout=300)


def main():
    bucket = storage.Client().bucket(BUCKET)

    # Lotes: o cadastro de entes e uma pasta por ano/anexo do RREO.
    lotes = [("entes", [RAW_DIR / "entes.json"])]
    for pasta in sorted((RAW_DIR / "rreo").glob("ano=*/anexo=*")):
        lotes.append((pasta.relative_to(RAW_DIR).as_posix(), sorted(pasta.glob("*.json"))))

    total_mb = 0
    for i, (prefixo, arquivos) in enumerate(lotes, start=1):
        local = STAGING_DIR / prefixo / FILE_NAME
        rows = to_ndjson_gz(arquivos, local)
        destino = f"{prefixo}/{FILE_NAME}"
        upload(bucket, local, destino)
        mb = local.stat().st_size / 1e6
        total_mb += mb
        print(f"[{i}/{len(lotes)}] gs://{BUCKET}/{destino}: {len(arquivos)} arquivos, {rows} linhas, {mb:.1f} MB")

    print(f"Total enviado: {total_mb:.1f} MB")


if __name__ == "__main__":
    main()
