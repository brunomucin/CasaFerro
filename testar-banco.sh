#!/usr/bin/env bash
# Casa Ferro | teste descartável do banco brasileiro. Execute: bash testar-banco.sh
# Requer Docker, curl e unzip. Sem portas publicadas ou dados da loja.
set -euo pipefail
tmp=$(mktemp -d)
db=''
cleanup() {
  if [[ -n "$db" ]]; then docker rm -fv "$db" >/dev/null; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
rev=dd49e8513be0fa97bb5446e9eeec1ce346ee2245
curl --retry 3 -fsSL "https://raw.githubusercontent.com/idempierelbr/idempierelbr/$rev/org.idempierelbr.core/data/seed/iDempiere_pg.jar" -o "$tmp/base.jar"
echo "1dff5ede08acf060fc5a314211796249d4dad9ca7885b53e405b14fd105278e5  $tmp/base.jar" | sha256sum -c -
db=$(docker run -d --network none -e POSTGRES_PASSWORD="$(openssl rand -hex 24)" -e POSTGRES_DB=casateste postgres:16)
for i in {1..60}; do
  if docker exec "$db" pg_isready -h 127.0.0.1 -U postgres -d casateste >/dev/null; then break; fi
  sleep 1
done
sql() { docker exec -i "$db" psql -X -v ON_ERROR_STOP=1 -U postgres -d casateste "$@"; }
sql -c 'CREATE ROLE adempiere LOGIN'
# A base LBR associa a soma de intervalo à subtração, gerando conflito no PostgreSQL 16.16.
unzip -p "$tmp/base.jar" iDempiere_pg.dmp | \
  sed '/^CREATE OPERATOR adempiere\.[+] (/,/^);$/s/COMMUTATOR = OPERATOR(adempiere\.-)/COMMUTATOR = OPERATOR(adempiere.+)/' | \
  sql -q >/dev/null
sql <<'SQL'
SET search_path=adempiere,public;
SELECT version FROM ad_system;
SELECT (SELECT count(*) FROM m_product) produtos,
       (SELECT count(*) FROM lbr_cfop) cfop,
       (SELECT count(*) FROM lbr_ncm) ncm,
       (SELECT count(*) FROM information_schema.tables
        WHERE table_schema='adempiere' AND left(table_name,4)='lbr_' AND table_type='BASE TABLE') tabelas_lbr;
BEGIN;
CREATE TEMP TABLE catalogo AS SELECT n AS codigo, 'Ferramenta ' || n AS nome FROM generate_series(1,8000) n;
CREATE UNIQUE INDEX ON catalogo(codigo);
SELECT count(*) AS itens_simulados FROM catalogo;
SELECT * FROM catalogo WHERE codigo=8000;
ROLLBACK;
SQL
echo 'Teste de banco concluído. A simulação não testa a interface nem a emissão fiscal.'
