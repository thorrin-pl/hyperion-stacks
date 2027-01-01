# Backup i zadania cykliczne

> Plik generowany automatycznie przez GitHub Actions z `x-backup:`, `labels:` oraz `environment:` / jawnych `env_file:` w plikach `compose.yaml`. Nie edytuj ręcznie.

Usługi z backupem: **0** | `strategy: none`: **1** | Bez deklaracji: **6**

| Stack / Usługa | Strategia | Harmonogram | Cel / Zakres | Retencja | Odtwarzanie | Uwagi |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| — | — | Brak wykrytych backupów | — | — | — | — |

## Usługi bez deklaracji ani wykrytego backupu

- [`cloudflared`](stacks/cloudflared/compose.yaml) — `cloudflared`
- [`docker-proxy`](stacks/docker-proxy/compose.yaml) — `docker-proxy`
- [`doco-cd`](doco-cd/compose.yaml) — `doco-cd`
- [`dozzle-agent`](stacks/dozzle-agent/compose.yaml) — `dozzle-agent`
- [`files-nginx`](stacks/files-nginx/compose.yaml) — `nginx`
- [`traefik`](stacks/traefik/compose.yaml) — `traefik`

<details><summary>Usługi bez backupu (<code>strategy: none</code>) — 1</summary>

| Stack / Usługa | Uwagi |
| :--- | :--- |
| [`ps3netsrv`](stacks/ps3netsrv/compose.yaml) — `ps3netsrv` | — |

</details>
