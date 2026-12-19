#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

DRY_RUN="${DRY_RUN:-0}"
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
  esac
done

C_CYAN='\033[0;36m'
C_GREEN='\033[0;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[0;31m'
C_RESET='\033[0m'

info()  { printf "${C_CYAN}[INFO]${C_RESET} %s\n" "$1"; }
ok()    { printf "${C_GREEN}[OK]${C_RESET}   %s\n" "$1"; }
warn()  { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$1"; }
err()   { printf "${C_RED}[ERR]${C_RESET}  %s\n" "$1" >&2; }

ask_default() {
  local prompt="$1"
  local default="$2"
  local reply
  read -r -p "$prompt [$default]: " reply
  echo "${reply:-$default}"
}

ask_yes_no() {
  local prompt="$1"
  local default="$2" # y or n
  local hint="[y/N]"
  [ "$default" = "y" ] && hint="[Y/n]"
  local reply
  read -r -p "$prompt $hint: " reply
  reply="${reply:-$default}"
  case "$reply" in
    [yYsS]*) return 0 ;;
    *) return 1 ;;
  esac
}

ensure_make() {
  if command -v make >/dev/null 2>&1; then
    return 0
  fi
  warn "'make' no está instalado en este servidor."
  if [ "$DRY_RUN" = "1" ]; then
    info "[DRY-RUN] Sugeriría instalar 'make' según el SO."
    return 0
  fi
  if ask_yes_no "¿Deseas instalar 'make' ahora?" "y"; then
    local sudo_cmd=""
    [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1 && sudo_cmd="sudo"
    if command -v dnf >/dev/null 2>&1; then
      $sudo_cmd dnf install -y make
    elif command -v yum >/dev/null 2>&1; then
      $sudo_cmd yum install -y make
    elif command -v apt-get >/dev/null 2>&1; then
      $sudo_cmd apt-get update && $sudo_cmd apt-get install -y make
    elif command -v apk >/dev/null 2>&1; then
      $sudo_cmd apk add --no-cache make
    else
      warn "No se detectó dnf/yum/apt-get/apk. Instala 'make' manualmente."
      return 0
    fi
    ok "'make' instalado."
  fi
}

generate_htpasswd_hash() {
  local user="$1"
  local pass="$2"
  if command -v htpasswd >/dev/null 2>&1; then
    htpasswd -nbB "$user" "$pass"
  elif command -v openssl >/dev/null 2>&1; then
    local hash
    hash=$(printf '%s' "$pass" | openssl passwd -apr1 -stdin)
    echo "${user}:${hash}"
  else
    err "Se requiere 'htpasswd' (apache2-utils) o 'openssl' para generar el hash de BasicAuth."
    return 1
  fi
}

echo ""
info "Configuración inicial de base-app-traefik"
if [ "$DRY_RUN" = "1" ]; then
  warn "Modo --dry-run activo: no se escribirá ni modificará ningún archivo."
fi
echo ""

ensure_make

if [ -f .env ] && [ "$DRY_RUN" != "1" ]; then
  warn "Ya existe un archivo .env en $SCRIPT_DIR."
  if ! ask_yes_no "¿Deseas reconfigurarlo (se sobrescribirá .env)?" "n"; then
    info "Conservando configuración actual."
    exit 0
  fi
fi

# 1. Entorno
ENVIRONMENT=$(ask_default "Entorno a desplegar (prod / dev)" "prod")
while [ "$ENVIRONMENT" != "prod" ] && [ "$ENVIRONMENT" != "dev" ]; do
  warn "Valor inválido. Usa 'prod' o 'dev'."
  ENVIRONMENT=$(ask_default "Entorno a desplegar (prod / dev)" "prod")
done

PROJECT_NAME=$(ask_default "Nombre del proyecto/contenedor (PROJECT_NAME)" "traefik")

if [ "$ENVIRONMENT" = "dev" ]; then
  DOMAIN_NAME=$(ask_default "Dominio base (DOMAIN_NAME)" "traefik.localhost")
else
  DOMAIN_NAME=$(ask_default "Dominio base (DOMAIN_NAME, opcional si solo usas Traefik)" "")
fi

# 2. TLS / Seguridad
TRAEFIK_ENTRYPOINTS="http"
TRAEFIK_TLS="false"
TRAEFIK_CERT_RESOLVER=""
TRAEFIK_MIDDLEWARES=""
ACME_EMAIL=""
ACME_MODE="http"
AWS_EC2_METADATA_DISABLED="false"
AWS_REGION="us-east-1"
AWS_ASSUME_ROLE_ARN=""
AWS_HOSTED_ZONE_ID=""
LOG_LEVEL="INFO"

if [ "$ENVIRONMENT" = "prod" ]; then
  TRAEFIK_ENTRYPOINTS="https"
  TRAEFIK_TLS="true"
  TRAEFIK_MIDDLEWARES="redirect-to-https@file"

  ACME_EMAIL=$(ask_default "Email para certificados Let's Encrypt (ACME)" "")
  while [ -z "$ACME_EMAIL" ]; do
    warn "El email de ACME es obligatorio para HTTPS en prod."
    ACME_EMAIL=$(ask_default "Email para certificados Let's Encrypt (ACME)" "")
  done

  echo "Método de validación SSL (ACME):"
  echo "  1) httpChallenge (leresolver - requiere puerto 80 accesible)"
  echo "  2) dnsChallenge  (dnsresolver - AWS Route53)"
  ACME_CHOICE=$(ask_default "Elige opción (1 o 2)" "1")
  if [ "$ACME_CHOICE" = "2" ]; then
    ACME_MODE="dns"
    TRAEFIK_CERT_RESOLVER="dnsresolver"
    while [ -z "$DOMAIN_NAME" ]; do
      warn "DOMAIN_NAME es obligatorio para el certificado wildcard en dnsChallenge."
      DOMAIN_NAME=$(ask_default "Dominio base (DOMAIN_NAME, ej: midominio.com)" "")
    done
    AWS_REGION=$(ask_default "AWS_REGION para Route53" "us-east-1")
    AWS_ASSUME_ROLE_ARN=$(ask_default "AWS_ASSUME_ROLE_ARN (opcional, Enter si usa rol de instancia)" "")
    AWS_HOSTED_ZONE_ID=$(ask_default "AWS_HOSTED_ZONE_ID (opcional)" "")
  else
    ACME_MODE="http"
    TRAEFIK_CERT_RESOLVER="leresolver"
  fi

  LOG_LEVEL=$(ask_default "Nivel de logs de Traefik (INFO / WARN / ERROR / DEBUG)" "INFO")
fi

# 3. Dashboard y seguridad
TRAEFIK_DASHBOARD_ENABLED="false"
DASHBOARD_DOMAIN="$DOMAIN_NAME"
TRAEFIK_DASHBOARD_MIDDLEWARES=""

if [ "$ENVIRONMENT" = "dev" ]; then
  if ask_yes_no "¿Activar Traefik Dashboard?" "y"; then
    TRAEFIK_DASHBOARD_ENABLED="true"
  fi
else
  if ask_yes_no "¿Activar Traefik Dashboard en prod (protegido con BasicAuth + HTTPS)?" "n"; then
    TRAEFIK_DASHBOARD_ENABLED="true"
    DEFAULT_DASH_DOMAIN="${DOMAIN_NAME:+traefik.${DOMAIN_NAME}}"
    DASHBOARD_DOMAIN=$(ask_default "Dominio para el Dashboard (ej: traefik.midominio.com)" "$DEFAULT_DASH_DOMAIN")
    while [ -z "$DASHBOARD_DOMAIN" ]; do
      warn "El dominio del Dashboard es obligatorio."
      DASHBOARD_DOMAIN=$(ask_default "Dominio para el Dashboard" "")
    done
    DASH_USER=$(ask_default "Usuario BasicAuth para Dashboard" "admin")
    read -r -s -p "Contraseña BasicAuth para Dashboard: " DASH_PASS
    echo ""
    while [ -z "$DASH_PASS" ]; do
      warn "La contraseña no puede estar vacía."
      read -r -s -p "Contraseña BasicAuth para Dashboard: " DASH_PASS
      echo ""
    done

    HTPASSWD_LINE=$(generate_htpasswd_hash "$DASH_USER" "$DASH_PASS")
    if [ "$DRY_RUN" = "1" ]; then
      info "[DRY-RUN] Generaría prod/conf.d/dashboard-auth.yaml para usuario '${DASH_USER}' (chmod 600)"
    else
      mkdir -p prod/conf.d
      cat > prod/conf.d/dashboard-auth.yaml <<EOF
http:
  middlewares:
    dashboard-auth:
      basicAuth:
        users:
          - "${HTPASSWD_LINE}"
EOF
      chmod 600 prod/conf.d/dashboard-auth.yaml
      ok "Middleware BasicAuth generado en prod/conf.d/dashboard-auth.yaml"
    fi
    TRAEFIK_DASHBOARD_MIDDLEWARES="dashboard-auth@file,redirect-to-https@file"
  else
    [ "$DRY_RUN" = "1" ] || rm -f prod/conf.d/dashboard-auth.yaml
  fi
fi

# 4. Profiles opcionales (métricas, herramientas, correo)
PROFILES=()
ENABLE_MONITORING="false"
GRAFANA_ANONYMOUS_AUTH="false"
GRAFANA_ALLOW_EMBEDDING="false"
GRAFANA_ADMIN_USER="admin"
GRAFANA_ADMIN_PASSWORD="admin"

if ask_yes_no "¿Activar monitoreo/métricas (Prometheus, Grafana, Loki, Tempo, Alloy)?" "n"; then
  PROFILES+=("monitoring")
  ENABLE_MONITORING="true"
  if [ "$ENVIRONMENT" = "prod" ] && [ -z "$DOMAIN_NAME" ]; then
    DOMAIN_NAME=$(ask_default "Dominio base para Grafana/Prometheus (ej: midominio.com)" "")
  fi
  GRAFANA_ADMIN_USER=$(ask_default "Usuario admin de Grafana" "admin")
  read -r -s -p "Contraseña admin de Grafana [admin]: " GRAF_PASS_INPUT
  echo ""
  GRAFANA_ADMIN_PASSWORD="${GRAF_PASS_INPUT:-admin}"
fi

if ask_yes_no "¿Activar Portainer (profile tools)?" "n"; then
  PROFILES+=("tools")
  if [ "$ENVIRONMENT" = "prod" ] && [ -z "$DOMAIN_NAME" ]; then
    DOMAIN_NAME=$(ask_default "Dominio base para Portainer (ej: midominio.com)" "")
  fi
fi

if [ "$ENVIRONMENT" = "dev" ]; then
  if ask_yes_no "¿Activar Mailpit (profile mail)?" "n"; then
    PROFILES+=("mail")
  fi
fi

COMPOSE_PROFILES=$(IFS=,; echo "${PROFILES[*]}")

# 5. Escribir .env (o mostrar resumen en --dry-run)
if [ "$DRY_RUN" = "1" ]; then
  echo ""
  info "[DRY-RUN] Resumen de .env que se generaría:"
  cat <<EOF
  PROJECT_NAME=${PROJECT_NAME}
  DOMAIN_NAME=${DOMAIN_NAME}
  ENVIRONMENT=${ENVIRONMENT}
  COMPOSE_PROFILES=${COMPOSE_PROFILES}
  TRAEFIK_ENTRYPOINTS=${TRAEFIK_ENTRYPOINTS}
  TRAEFIK_TLS=${TRAEFIK_TLS}
  TRAEFIK_CERT_RESOLVER=${TRAEFIK_CERT_RESOLVER}
  TRAEFIK_MIDDLEWARES=${TRAEFIK_MIDDLEWARES}
  TRAEFIK_DASHBOARD_ENABLED=${TRAEFIK_DASHBOARD_ENABLED}
  DASHBOARD_DOMAIN=${DASHBOARD_DOMAIN}
  TRAEFIK_DASHBOARD_MIDDLEWARES=${TRAEFIK_DASHBOARD_MIDDLEWARES}
  AWS_REGION=${AWS_REGION}
  AWS_ASSUME_ROLE_ARN=${AWS_ASSUME_ROLE_ARN}
  AWS_HOSTED_ZONE_ID=${AWS_HOSTED_ZONE_ID}
  GRAFANA_ADMIN_USER=${GRAFANA_ADMIN_USER}
  GRAFANA_ADMIN_PASSWORD=***
EOF
  if [ "$ENVIRONMENT" = "prod" ]; then
    info "[DRY-RUN] Generaría prod/traefik.yaml (log.level=${LOG_LEVEL}, email=${ACME_EMAIL}, acme=${ACME_MODE}, metrics=${ENABLE_MONITORING})"
    info "[DRY-RUN] Crearía prod/acme/acme.json (chmod 600)"
    if [ "$ACME_MODE" = "dns" ]; then
      info "[DRY-RUN] Generaría prod/conf.d/dns-wildcard.yaml para *.${DOMAIN_NAME} y prod/acme/acme-dns.json (chmod 600)"
    fi
  fi
  echo ""
  ok "[DRY-RUN] Simulación completada. No se modificó ningún archivo."
  exit 0
fi

cat > .env <<EOF
PROJECT_NAME=${PROJECT_NAME}
DOMAIN_NAME=${DOMAIN_NAME}
ENVIRONMENT=${ENVIRONMENT}

COMPOSE_PROFILES=${COMPOSE_PROFILES}

# Traefik Dynamic Config
TRAEFIK_ENTRYPOINTS=${TRAEFIK_ENTRYPOINTS}
TRAEFIK_TLS=${TRAEFIK_TLS}
TRAEFIK_CERT_RESOLVER=${TRAEFIK_CERT_RESOLVER}
TRAEFIK_MIDDLEWARES=${TRAEFIK_MIDDLEWARES}

# Traefik Dashboard
TRAEFIK_DASHBOARD_ENABLED=${TRAEFIK_DASHBOARD_ENABLED}
DASHBOARD_DOMAIN=${DASHBOARD_DOMAIN}
TRAEFIK_DASHBOARD_MIDDLEWARES=${TRAEFIK_DASHBOARD_MIDDLEWARES}

# AWS Route53
AWS_EC2_METADATA_DISABLED=${AWS_EC2_METADATA_DISABLED}
AWS_REGION=${AWS_REGION}
AWS_ASSUME_ROLE_ARN=${AWS_ASSUME_ROLE_ARN}
AWS_HOSTED_ZONE_ID=${AWS_HOSTED_ZONE_ID}

# Grafana Config
GRAFANA_ANONYMOUS_AUTH=${GRAFANA_ANONYMOUS_AUTH}
GRAFANA_ALLOW_EMBEDDING=${GRAFANA_ALLOW_EMBEDDING}
GRAFANA_ADMIN_USER=${GRAFANA_ADMIN_USER}
GRAFANA_ADMIN_PASSWORD=${GRAFANA_ADMIN_PASSWORD}
EOF
chmod 600 .env
ok "Archivo .env generado (chmod 600)."

# 6. Si es prod, generar prod/traefik.yaml y acme.json
if [ "$ENVIRONMENT" = "prod" ]; then
  mkdir -p prod/acme prod/conf.d
  cp prod/traefik.yaml.dist prod/traefik.yaml

  sed -i "s|__TRAEFIK_DASHBOARD__|${TRAEFIK_DASHBOARD_ENABLED}|g" prod/traefik.yaml
  sed -i "s|__LOG_LEVEL__|${LOG_LEVEL}|g" prod/traefik.yaml
  sed -i "s|__ACME_EMAIL__|${ACME_EMAIL}|g" prod/traefik.yaml

  if [ "$ENABLE_MONITORING" = "true" ]; then
    sed -i 's|^# metrics:|metrics:|; s|^#   prometheus: {}|  prometheus: {}|' prod/traefik.yaml
  fi

  if [ "$ACME_MODE" = "dns" ]; then
    sed -i '/# __DNS_RESOLVER_START__/,/# __DNS_RESOLVER_END__/ s|^  # |  |' prod/traefik.yaml
    DOMAIN_REGEX="${DOMAIN_NAME//./\\.}"
    cp prod/dnsChallenge/traefik_dynamic.yml prod/conf.d/dns-wildcard.yaml
    sed -i "s|__DOMAIN_NAME__|${DOMAIN_NAME}|g; s|__DOMAIN_REGEX__|${DOMAIN_REGEX}|g" prod/conf.d/dns-wildcard.yaml
    touch prod/acme/acme-dns.json
    chmod 600 prod/acme/acme-dns.json
    ok "Configuración wildcard Route53 generada en prod/conf.d/dns-wildcard.yaml"
  else
    rm -f prod/conf.d/dns-wildcard.yaml
  fi

  touch prod/acme/acme.json
  chmod 600 prod/acme/acme.json
  ok "Archivo prod/traefik.yaml y certificados ACME preparados (chmod 600)."
fi

echo ""
ok "Configuración completada. Puedes iniciar con: make up"
