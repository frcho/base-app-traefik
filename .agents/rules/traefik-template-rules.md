---
name: traefik-template-rules
description: Guardrails for maintaining the base-app-traefik v3 template repository.
trigger: always_on
---

# Traefik Template Rules

## 1. Plantillas vs. archivos generados
- Editar siempre las plantillas versionadas (`env.dist`, `prod/traefik.yaml.dist`, `prod/dnsChallenge/traefik_dynamic.yml`, `setup.sh`).
- Nunca commitear archivos generados por entorno o con secretos: `.env`, `prod/traefik.yaml`, `prod/acme/*.json`, `prod/conf.d/dashboard-auth.yaml`, `prod/conf.d/dns-wildcard.yaml`.

## 2. Estándar Traefik v3
- Usar sintaxis RE2 en `HostRegexp` (no usar `{nombre:regex}` de Traefik v2).
- Usar `noop@internal` para routers sin backend real (redirecciones o catch-all ACME); evitar servicios dummy con IPs falsas.
- Mantener `providers.docker.network: "app"` y `exposedbydefault: false`.

## 3. Seguridad y operación en `prod`
- Nunca exponer `:8080` al host ni activar `api.insecure: true` en `prod`.
- Si se habilita el dashboard en `prod`, debe ir por HTTPS y protegido con `dashboard-auth@file` (`BasicAuth`).
- No hardcodear emails, contraseñas, tokens ni `AWS_ASSUME_ROLE_ARN` / `AWS_HOSTED_ZONE_ID` reales en `compose.yaml` o archivos `.dist`.
- Mantener logs de Traefik hacia `stdout` (rotados por `json-file` en `compose.yaml`), nunca a `/tmp/*.log` dentro del contenedor.
- Mantener permisos `600` en archivos ACME (`prod/acme/*.json`).
