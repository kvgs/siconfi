import argparse
import json
from datetime import date
from pathlib import Path

import requests

from siconfi_api import get_all

RAW_DIR = Path("data/raw")
ANEXOS = ["RREO-Anexo 01", "RREO-Anexo 02"]
TIPOS = ["RREO", "RREO Simplificado"]
# De 2015 até o último ano completo: em 2027, o pipeline passa a baixar 2026 sozinho.
ANOS = list(range(2015, date.today().year))


def save_json(data, path):
    """Salva os dados em JSON, criando as pastas que faltarem.

    Grava primeiro num arquivo .tmp e só depois renomeia: se o script for
    interrompido no meio da gravação, não sobra um arquivo pela metade.
    """
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_suffix(".tmp")
    with open(tmp_path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False)
    tmp_path.replace(path)


def load_entes():
    """Lê o cadastro de entes do disco; se ainda não existir, baixa da API e salva."""
    path = RAW_DIR / "entes.json"
    if path.exists():
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    entes = get_all("entes", {})
    save_json(entes, path)
    return entes


def get_scope(entes):
    """Filtra União, estados (com DF) e municípios de SP."""
    uniao = [e for e in entes if e["cod_ibge"] == 1]
    estados = [e for e in entes if 10 <= e["cod_ibge"] <= 99]
    municipios_sp = [e for e in entes if e["uf"] == "SP" and e["cod_ibge"] >= 1000000]
    return uniao, estados, municipios_sp


def download_rreo(cod_ibge, ano, anexo, preferido=None):
    """Baixa um anexo do RREO do 6º bimestre. Tenta um tipo e, se vier vazio, o outro.

    Se `preferido` for informado (o tipo que o ente usou da última vez), ele é tentado primeiro.
    """
    tipos = TIPOS
    if preferido == "RREO Simplificado":
        tipos = ["RREO Simplificado", "RREO"]
    for tipo in tipos:
        params = {
            "an_exercicio": ano,
            "nr_periodo": 6,
            "co_tipo_demonstrativo": tipo,
            "no_anexo": anexo,
            "id_ente": cod_ibge,
        }
        items = get_all("rreo", params)
        if items:
            return tipo, items
    return None, []


def rreo_path(cod_ibge, ano, anexo):
    """Monta o caminho do arquivo: data/raw/rreo/ano=AAAA/anexo=NN/COD.json"""
    numero_anexo = anexo[-2:]
    return RAW_DIR / "rreo" / f"ano={ano}" / f"anexo={numero_anexo}" / f"{cod_ibge}.json"


def deve_pular(path, ano, ano_minimo_revisar):
    """Pula o que já está em disco, exceto os vazios ([]) dos anos recentes.

    Um vazio significa "ainda não entregou". Nos anos recentes, o ente pode entregar
    com atraso, então o arquivo vazio é pedido de novo.
    """
    if not path.exists():
        return False
    if ano >= ano_minimo_revisar and path.stat().st_size <= 2:  # o arquivo contém só "[]"
        return False
    return True


def run(entes, anos, revisar_vazios=0):
    """Baixa o RREO de cada ente, ano e anexo. Pula o que já está em disco.

    revisar_vazios: quantos dos últimos anos têm os arquivos vazios pedidos de novo.
    """
    ano_minimo_revisar = max(anos) - revisar_vazios + 1 if revisar_vazios else max(anos) + 1
    resumo = {"RREO": 0, "RREO Simplificado": 0, "vazio": 0, "pulado": 0, "erro": 0}
    total = len(entes) * len(anos) * len(ANEXOS)
    n = 0
    for ente in entes:
        preferido = None  # último tipo que este ente usou
        for ano in anos:
            for anexo in ANEXOS:
                n += 1
                path = rreo_path(ente["cod_ibge"], ano, anexo)
                if deve_pular(path, ano, ano_minimo_revisar):
                    resumo["pulado"] += 1
                    continue
                try:
                    tipo, items = download_rreo(ente["cod_ibge"], ano, anexo, preferido)
                except (requests.RequestException, ValueError) as erro:
                    resumo["erro"] += 1
                    print(f"[{n}/{total}] ERRO {ente['ente']} {ano} {anexo}: {erro}")
                    continue
                save_json(items, path)
                if tipo:
                    preferido = tipo
                resumo[tipo or "vazio"] += 1
                print(f"[{n}/{total}] {ente['ente']} {ano} {anexo}: {tipo or 'vazio'} ({len(items)} linhas)")
    return resumo


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Baixa o RREO do Siconfi para o escopo do projeto.")
    parser.add_argument("--teste", action="store_true", help="roda só 3 entes e 2 anos")
    parser.add_argument(
        "--revisar-vazios", type=int, default=0, metavar="N",
        help="pede de novo os relatórios vazios dos últimos N anos (entregas atrasadas)",
    )
    args = parser.parse_args()

    uniao, estados, municipios_sp = get_scope(load_entes())
    escopo = uniao + estados + municipios_sp
    anos = ANOS

    if args.teste:
        escopo = escopo[:3]
        anos = [2015, 2025]

    resumo = run(escopo, anos, args.revisar_vazios)
    print("Resumo:", resumo)
