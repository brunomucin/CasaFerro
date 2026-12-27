#!/usr/bin/env bash
# Demonstração descartável para Linux x86_64 e GitHub Codespaces com Docker.
# Rode bash demo.sh. Mantenha 18080 privada e abra /webui/. Ctrl+C encerra.
# Não use dados da loja. O banco temporário é removido ao encerrar.
set -eo pipefail
if [[ ${1:-} != --interno ]]; then
  docker build -t casaferro-demo:13 - <<'BUILD'
FROM postgres:16-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates python3 unzip openjdk-17-jdk-headless fonts-dejavu-core openssl && rm -rf /var/lib/apt/lists/*
ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
USER postgres
WORKDIR /tmp
BUILD
  exec docker run --rm -i --init -p 127.0.0.1:18080:18080 --entrypoint bash casaferro-demo:13 -c 'cat >/tmp/demo.sh && bash /tmp/demo.sh --interno' < "$0"
fi
umask 077
cd /tmp
export PATH="$JAVA_HOME/bin:$PATH"
export PGHOST=127.0.0.1 PGPORT=54678 PGUSER=postgres PGDATABASE=casateste
export IDEMPIERE_HOME=/tmp/idempiere.gtk.linux.x86_64/idempiere-server
rev=dd49e8513be0fa97bb5446e9eeec1ce346ee2245
curl -fsSL --retry 3 https://downloads.sourceforge.net/project/idempiere/v13/daily-server/idempiereServer13Daily.gtk.linux.x86_64.zip -o server.zip
echo '10fc8fceaeb69b3b812d7e81dcb38bf59ea76121955755aac6c026bb24334732  server.zip' | sha256sum -c - || { echo 'A distribuição diária mudou. Revalide a compatibilidade antes de atualizar.'; exit 1; }
unzip -q server.zip
curl -fsSL --retry 3 "https://codeload.github.com/idempierelbr/idempierelbr/tar.gz/$rev" -o lbr.tgz
mkdir lbr classes
tar xzf lbr.tgz --strip-components=1 -C lbr
cd lbr
plugins=$IDEMPIERE_HOME/plugins
unzip -p "$plugins"/org.adempiere.base_*.jar lib/bsh.jar >/tmp/bsh.jar
find org.idempierelbr.*/src -name '*.java' |grep -v '^org.idempierelbr.test/' >/tmp/listjava
python3 - <<'PY'
from pathlib import Path
for p in map(Path,open('/tmp/listjava').read().splitlines()):
 b=p.read_bytes()
 try:s=b.decode('utf-8-sig')
 except UnicodeDecodeError:s=b.decode('latin-1')
 if s.encode()!=b:p.write_text(s)
PY
javac -encoding UTF-8 -proc:none -d /tmp/classes -cp "$(realpath "$plugins"/org.apache.ant_*/lib/ant.jar):/tmp/bsh.jar:$(realpath "$plugins"/org.adempiere.ui.zk_*):$plugins/*:$(find . -path '*/lib/*.jar' |paste -sd:)" @/tmp/listjava
initdb -D /tmp/db -U postgres -A trust --locale=C -E UTF8 >/dev/null
pg_ctl -D /tmp/db -l /tmp/db.log -o "-k /tmp -h 127.0.0.1 -p 54678" start
psql -X -v ON_ERROR_STOP=1 -d postgres -c 'CREATE ROLE adempiere LOGIN' -c 'CREATE DATABASE casateste OWNER adempiere' -c 'ALTER ROLE adempiere SET search_path=adempiere,public'
# A base LBR associa a soma de intervalo à subtração, gerando conflito no PostgreSQL 16.16.
unzip -p org.idempierelbr.core/data/seed/iDempiere_pg.jar iDempiere_pg.dmp | \
  sed '/^CREATE OPERATOR adempiere\.[+] (/,/^);$/s/COMMUTATOR = OPERATOR(adempiere\.-)/COMMUTATOR = OPERATOR(adempiere.+)/' | \
  psql -X -q -v ON_ERROR_STOP=1 >/dev/null
cd "$IDEMPIERE_HOME"
pw=$(openssl rand -hex 12)
printf '%s\n' "$JAVA_HOME" "-Xms128m -Xmx1024m" "$IDEMPIERE_HOME" "$pw" localhost CasaFerro Demo Local SP BR 127.0.0.1 18080 18443 N 2 127.0.0.1 54678 casateste adempiere "$pw" "$pw" localhost info "$pw" info@localhost Y |timeout 120 ./console-setup.sh >/tmp/setup.log 2>&1
grep -q 'BUILD SUCCESSFUL' /tmp/setup.log
echo 'Atualizando banco de demonstração...'
bash utils/RUN_SyncDB.sh >/tmp/core.log 2>&1 || { tail -20 /tmp/core.log; exit 1; }
bash utils/RUN_SyncDB.sh /tmp/lbr/org.idempierelbr.core/migration >/tmp/lbr.log 2>&1 || { tail -20 /tmp/lbr.log; exit 1; }
./sign-database-build.sh >/tmp/sign.log 2>&1
python3 - /tmp/lbr "$IDEMPIERE_HOME" /tmp/classes <<'PY'
from pathlib import Path
import sys,zipfile
root,server,classes=map(Path,sys.argv[1:])
info=server/'configuration/org.eclipse.equinox.simpleconfigurator/bundles.info'
lines=[l for l in info.read_text().splitlines() if not l.startswith('org.idempierelbr.')]
for src in sorted(root.glob('org.idempierelbr.*/src')):
 m=src.parent
 if m.name.endswith('.test'): continue
 manifest=(m/'META-INF/MANIFEST.MF').read_text().replace('13.0.0.qualifier','13.0.0.local')
 name=manifest.split('Bundle-SymbolicName: ')[1].splitlines()[0].split(';')[0]
 jar='plugins/'+name+'_13.0.0.local.jar'
 with zipfile.ZipFile(server/jar,'w',compression=8) as z:
  z.writestr('META-INF/MANIFEST.MF',manifest.rstrip()+'\n\n')
  for d in ['OSGI-INF','lib','resources','src']:
   for p in (m/d).rglob('*'):
    if not p.is_file():continue
    rel=p.relative_to(src if d=='src' else m)
    if p.suffix=='.java':
     for c in (classes/rel.parent).glob(rel.stem+'*.class'):
      if c.stem.split('$')[0]==rel.stem:z.write(c,c.relative_to(classes))
    else:z.write(p,rel)
  if not name.endswith('jasperfonts'):assert any(n.endswith('.class') for n in z.namelist()),name
 lines.append(f"{name},13.0.0.local,{jar},5,"+('false' if 'Fragment-Host:' in manifest else 'true'))
info.write_text('\n'.join(lines)+'\n')

PY
export HOST=127.0.0.1
export JAVA_OPTS="-Xms128m -Xmx1024m -DIDEMPIERE_HOME=$IDEMPIERE_HOME -Djetty.http.host=0.0.0.0"
echo 'Iniciando iDempiere. Abra a porta privada 18080 no caminho /webui/'
exec ./idempiere-server.sh
