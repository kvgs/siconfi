import time

import requests

BASE_URL = "https://apidatalake.tesouro.gov.br/ords/cdwhprd/siconfi/tt/"
MIN_INTERVAL = 1.0  # segundos entre o início de uma chamada e o da próxima (limite da API)

# Uma sessão reaproveita a mesma conexão entre as chamadas, em vez de abrir uma nova a cada vez.
session = requests.Session()
_last_call = 0.0


def get_page(endpoint, params):
    """Faz uma chamada à API do Siconfi e devolve o JSON como dicionário."""
    global _last_call
    # Espera só o que falta para completar 1 segundo desde a chamada anterior.
    wait = MIN_INTERVAL - (time.monotonic() - _last_call)
    if wait > 0:
        time.sleep(wait)
    _last_call = time.monotonic()

    url = BASE_URL + endpoint
    response = session.get(url, params=params, timeout=60)
    response.raise_for_status()
    return response.json()


def get_all(endpoint, params):
    """Busca todas as páginas de um endpoint e devolve a lista completa de itens."""
    items = []
    offset = 0
    while True:
        data = get_page(endpoint, {**params, "offset": offset})
        items.extend(data["items"])
        if not data["hasMore"]:
            break
        offset += len(data["items"])
    return items


if __name__ == "__main__":
    # Diagnóstico: mede quanto cada chamada demora.
    for i in range(1, 6):
        inicio = time.monotonic()
        data = get_page("extrato_entregas", {"id_ente": 3507209, "an_referencia": 2024})
        print(f"chamada {i}: {time.monotonic() - inicio:.1f} s (count {data['count']})")
