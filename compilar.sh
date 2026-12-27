#!/usr/bin/env bash
# Compila as duas partes da versão 13 sem publicar serviços.
# No Codespaces com Docker, execute bash compilar.sh
set -euo pipefail
base="$HOME/.cache/casaferro-13"
mkdir -p "$base/maven"
fonte() {
  local nome=${1##*/} rev=$2
  if [[ ! -d "$base/$nome" ]]; then
    local tmp
    tmp=$(mktemp -d "$base/src.XXXXXX")
    curl -fsSL --retry 3 "https://codeload.github.com/$1/tar.gz/$rev" -o "$tmp.tgz"
    tar -xzf "$tmp.tgz" --strip-components=1 -C "$tmp"
    rm "$tmp.tgz"
    echo "$rev" >"$tmp/.revisao"
    mv "$tmp" "$base/$nome"
  fi
  [[ $(cat "$base/$nome/.revisao") == "$rev" ]]
}
fonte idempiere/idempiere c4fceddbd21472217ba6294c6b597922c878f191
fonte idempierelbr/idempierelbr dd49e8513be0fa97bb5446e9eeec1ce346ee2245
for projeto in idempiere idempierelbr; do
  docker run --rm -v "$base:/fontes" -w "/fontes/$projeto" \
    -u "$(id -u):$(id -g)" -e MAVEN_CONFIG=/fontes/maven \
    -e MAVEN_OPTS=-Duser.home=/fontes/maven \
    maven:3.9-eclipse-temurin-17 mvn -B -ntp -Dmaven.repo.local=/fontes/maven/repository verify
done
test -d "$base/idempierelbr/org.idempierelbr.extensions.p2/target/repository/plugins"
echo "Compilação concluída em $base. O servidor ainda precisa ser configurado."
