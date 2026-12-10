"""Baixa o IPCA do IBGE e gera o seed do dbt com o índice médio de cada ano.

Fonte: API SIDRA do IBGE, tabela 1737, variável 2266
(IPCA - número-índice, base dezembro de 1993 = 100), série mensal.

Os valores do RREO são fluxos do ano inteiro (receita e despesa acumuladas de janeiro a
dezembro), então a correção usa a média dos 12 índices mensais de cada ano.
"""
import csv
from datetime import date
from pathlib import Path

import requests

URL = "https://apisidra.ibge.gov.br/values/t/1737/n1/all/v/2266/p/{inicio}01-{fim}12"
PRIMEIRO_ANO = 2015
ULTIMO_ANO = date.today().year - 1  # o último ano completo, o mesmo da ingestão
SEED_PATH = Path("dbt/seeds/ipca_anual.csv")


def baixar_indices_mensais():
    """Devolve uma lista de (ano, mes, indice) da série mensal do IPCA."""
    url = URL.format(inicio=PRIMEIRO_ANO, fim=ULTIMO_ANO)
    response = requests.get(url, timeout=60)
    response.raise_for_status()
    linhas = response.json()[1:]  # a primeira linha é o cabeçalho
    return [(int(l["D3C"][:4]), int(l["D3C"][4:]), float(l["V"])) for l in linhas]


def main():
    por_ano = {}
    for ano, _mes, indice in baixar_indices_mensais():
        por_ano.setdefault(ano, []).append(indice)

    SEED_PATH.parent.mkdir(parents=True, exist_ok=True)
    with open(SEED_PATH, "w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(["ano", "indice_medio", "meses"])
        for ano in sorted(por_ano):
            indices = por_ano[ano]
            if len(indices) < 12:
                # Ex.: rodando no início de janeiro, o IPCA de dezembro ainda não saiu.
                # O ano fica de fora, e o teste ipca_cobre_todos_os_anos do dbt avisa.
                print(f"{ano}: só {len(indices)} meses publicados, ano ignorado por enquanto")
                continue
            writer.writerow([ano, round(sum(indices) / len(indices), 4), len(indices)])
            print(f"{ano}: média de {len(indices)} meses = {sum(indices) / len(indices):.2f}")

    print(f"Seed gravado em {SEED_PATH}")


if __name__ == "__main__":
    main()
