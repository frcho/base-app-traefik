.DEFAULT_GOAL := help
SHELL := /usr/bin/env bash

.PHONY: help setup up down restart logs status shell validate dashboard-local dashboard-restore

help:
	@echo "Uso: make <target>"
	@echo ""
	@echo "Targets disponibles:"
	@echo "  setup     Ejecuta el asistente interactivo de configuración (./setup.sh; soporta DRY_RUN=1)"
	@echo "  up        Configura (si falta .env/traefik.yaml), crea red 'app' y levanta el stack"
	@echo "  down      Detiene y remueve los contenedores del stack"
	@echo "  restart   Reinicia el stack (down + up)"
	@echo "  logs      Muestra los logs en tiempo real"
	@echo "  status    Muestra el estado de los contenedores"
	@echo "  shell             Abre una shell en el contenedor (SERVICE=traefik por defecto)"
	@echo "  dashboard-local   Habilita temporalmente el dashboard en 127.0.0.1:8080 para túnel SSM y restaura al salir"
	@echo "  dashboard-restore Restaura manualmente la configuración si dashboard-local quedó abierto"
	@echo "  validate          Valida la sintaxis de compose.yaml"

setup:
	@./setup.sh $(if $(filter 1 true,$(DRY_RUN)),--dry-run,)

up:
	@set -euo pipefail; \
	if [ ! -f .env ]; then \
		echo "No se encontró .env. Ejecutando asistente de configuración..."; \
		./setup.sh; \
	fi; \
	ENV_MODE=$$(grep -E '^ENVIRONMENT=' .env | head -n1 | cut -d'=' -f2- || echo "dev"); \
	if [ "$$ENV_MODE" = "prod" ] && [ ! -f prod/traefik.yaml ]; then \
		echo "Falta prod/traefik.yaml para entorno prod. Ejecutando asistente de configuración..."; \
		./setup.sh; \
	fi; \
	if [ "$$ENV_MODE" = "prod" ] && [ -d prod/acme ]; then \
		chmod 600 prod/acme/*.json 2>/dev/null || true; \
	fi; \
	if docker network ls --format '{{.Name}}' | grep -qx "app"; then \
		echo "Network 'app' already exists"; \
	else \
		echo "Creating network 'app'"; \
		docker network create app; \
	fi; \
	docker compose up -d

down:
	@docker compose down

restart: down up

logs:
	@docker compose logs -f

status:
	@docker compose ps

SERVICE ?= traefik
shell:
	@docker compose exec $(SERVICE) sh

dashboard-local:
	@./dashboard-local.sh

dashboard-restore:
	@./dashboard-local.sh --restore

validate:
	@docker compose config --quiet
	@echo "compose.yaml válido"
