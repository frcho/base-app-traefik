# AGENTS.md — base-app-traefik

Plantilla modular de **Traefik v3** como proxy inverso con stack opcional de observabilidad (`monitoring`), Portainer (`tools`) y Mailpit (`mail`) controlado por `COMPOSE_PROFILES`.

## Estructura clave
- `compose.yaml`: definición de servicios, redes (`app` externa, `internal` aislada) y límites de recursos.
- `Makefile`: punto de entrada operativo (`make setup`, `make up`, `make down`, `make validate`, `make status`, `make logs`).
- `setup.sh`: asistente interactivo que genera `.env`, `prod/traefik.yaml`, `prod/acme/*.json`, `prod/conf.d/dashboard-auth.yaml` y `prod/conf.d/dns-wildcard.yaml`.
- `env.dist`, `prod/traefik.yaml.dist`, `prod/dnsChallenge/traefik_dynamic.yml`: plantillas versionadas.
- `prod/conf.d/`: middlewares y reglas dinámicas (`middlewares.yaml`, `redirect-dyamic.yaml`).
- `dev/`: configuración local para desarrollo.

## Validación tras cambios
Ejecutar siempre antes de concluir modificaciones:
```bash
bash -n setup.sh
make validate
```
Si se modifican archivos YAML en `dev/` o `prod/`, validar sintaxis con `yaml.safe_load`.
