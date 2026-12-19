#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

OVERRIDE_FILE=".compose.dashboard-local.yaml"
PORT="${DASHBOARD_LOCAL_PORT:-8080}"

ENV_MODE="prod"
if [ -f .env ]; then
  ENV_MODE=$(grep -E '^ENVIRONMENT=' .env | head -n1 | cut -d'=' -f2- || echo "prod")
fi

TRAEFIK_CFG="${ENV_MODE}/traefik.yaml"
BACKUP_CFG="${ENV_MODE}/.traefik.yaml.bak"

restore_state() {
  echo ""
  echo "[INFO] Restaurando configuración original de Traefik..."
  if [ -f "$BACKUP_CFG" ]; then
    mv "$BACKUP_CFG" "$TRAEFIK_CFG"
  fi
  rm -f "$OVERRIDE_FILE"
  docker compose up -d traefik >/dev/null
  echo "[OK]   Dashboard local cerrado y configuración restaurada."
}

if [ "${1:-}" = "--restore" ]; then
  restore_state
  exit 0
fi

if [ ! -f "$TRAEFIK_CFG" ]; then
  echo "[ERR]  No se encontró $TRAEFIK_CFG. Ejecuta primero: make setup" >&2
  exit 1
fi

if [ ! -f "$BACKUP_CFG" ]; then
  cp "$TRAEFIK_CFG" "$BACKUP_CFG"
fi

trap restore_state EXIT INT TERM

# Habilitar dashboard solo en modo insecure interno (enlazado únicamente a 127.0.0.1)
sed -i 's|^\([[:space:]]*dashboard:\).*|\1 true|; s|^\([[:space:]]*insecure:\).*|\1 true|' "$TRAEFIK_CFG"

cat > "$OVERRIDE_FILE" <<EOF
services:
  traefik:
    ports:
      - "127.0.0.1:${PORT}:8080"
EOF

echo "[INFO] Levantando Traefik con dashboard solo en 127.0.0.1:${PORT}..."
docker compose -f compose.yaml -f "$OVERRIDE_FILE" up -d traefik

echo ""
echo "[OK]   Dashboard habilitado temporalmente en 127.0.0.1:${PORT} (no expuesto a internet)."
echo "[INFO] Desde tu máquina local ejecuta un túnel SSM:"
echo "       aws ssm start-session --target <INSTANCE_ID> --region us-east-1 --profile <AWS_PROFILE> --document-name AWS-StartPortForwardingSession --parameters '{\"portNumber\":[\"${PORT}\"],\"localPortNumber\":[\"${PORT}\"]}'"
echo "       Luego abre en tu navegador: http://localhost:${PORT}"
echo ""
read -r -p "Presiona Enter (o Ctrl+C) cuando termines para restaurar todo automáticamente..." _ || true
