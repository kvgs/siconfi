-- Consultas de conferência da camada bronze (Etapa 4).
-- Rodadas no console do BigQuery. Os resultados estão resumidos no README.

-- 1. Linhas e entes por ano (total esperado: 7.115.994 linhas)
SELECT exercicio, COUNT(*) AS linhas, COUNT(DISTINCT cod_ibge) AS entes
FROM `siconfi-kvgs.bronze.rreo`
GROUP BY exercicio
ORDER BY exercicio;

-- 2. O filtro de receita pega todos os entes que têm Anexo 01?
SELECT
  esfera,
  exercicio,
  COUNT(DISTINCT cod_ibge) AS entes_com_anexo_01,
  COUNT(DISTINCT IF(
    cod_conta = 'ReceitasExcetoIntraOrcamentarias'
    AND coluna = 'Até o Bimestre (c)',
    cod_ibge, NULL)) AS entes_com_receita
FROM `siconfi-kvgs.bronze.rreo`
WHERE anexo = 'RREO-Anexo 01'
  AND esfera IN ('U', 'E', 'M')
GROUP BY esfera, exercicio
ORDER BY esfera, exercicio;

-- 3. O filtro de saúde pega todos os entes que têm Anexo 02?
--    A coluna de liquidadas às vezes vem só como "Até o Bimestre (d)" (ex.: RN 2015, BA 2016).
SELECT
  esfera,
  exercicio,
  COUNT(DISTINCT cod_ibge) AS entes_com_anexo_02,
  COUNT(DISTINCT IF(
    cod_conta = 'RREO2TotalDespesas'
    AND conta = 'Saúde'
    AND UPPER(coluna) LIKE '%ATÉ O BIMESTRE (D)',
    cod_ibge, NULL)) AS entes_com_saude
FROM `siconfi-kvgs.bronze.rreo`
WHERE anexo = 'RREO-Anexo 02'
GROUP BY esfera, exercicio
ORDER BY esfera, exercicio;

-- 4. Quem não passa no filtro de saúde (inclui a esfera C, de consórcios)
SELECT
  exercicio,
  esfera,
  cod_ibge,
  ANY_VALUE(instituicao) AS instituicao,
  ANY_VALUE(demonstrativo) AS demonstrativo,
  COUNT(*) AS linhas_anexo_02
FROM `siconfi-kvgs.bronze.rreo`
WHERE anexo = 'RREO-Anexo 02'
  AND esfera IN ('M', 'C')
GROUP BY exercicio, esfera, cod_ibge
HAVING COUNTIF(
  cod_conta = 'RREO2TotalDespesas'
  AND conta = 'Saúde'
  AND UPPER(coluna) LIKE '%ATÉ O BIMESTRE (D)'
) = 0
ORDER BY esfera, exercicio;

-- 5. Prévia da pergunta 1: receita por habitante dos estados em 2024
SELECT
  uf,
  populacao,
  ROUND(valor / 1e9, 1) AS receita_bilhoes,
  ROUND(SAFE_DIVIDE(valor, populacao), 0) AS receita_por_habitante
FROM `siconfi-kvgs.bronze.rreo`
WHERE exercicio = 2024
  AND esfera = 'E'
  AND anexo = 'RREO-Anexo 01'
  AND cod_conta = 'ReceitasExcetoIntraOrcamentarias'
  AND coluna = 'Até o Bimestre (c)'
ORDER BY receita_por_habitante DESC;
