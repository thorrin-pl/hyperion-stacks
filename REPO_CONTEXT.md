# Repo Context Snapshot

Automatycznie generowany plik zbiorczy ze wszystkimi jawnymi konfiguracjami stacków.
Pliki zaszyfrowane (SOPS / Ansible Vault) oraz sekrety są celowo pomijane.

## Spis plików

- `.doco-cd.yaml`
- `.github/dependabot.yaml`
- `.github/workflows/bump-version.yml`
- `.github/workflows/dependabot-ai-review.yaml`
- `.github/workflows/update-context.yml`
- `.github/workflows/update-docs.yml`
- `.gitleaks.toml`
- `.pre-commit-config.yaml`
- `doco-cd/compose.yaml`
- `stacks/backrest/compose.yml`
- `stacks/cloudflared/compose.yaml`
- `stacks/docker-proxy/compose.yaml`
- `stacks/dozzle-agent/compose.yaml`
- `stacks/files-nginx/compose.yaml`
- `stacks/ps3netsrv/compose.yaml`
- `stacks/traefik/compose.yaml`

## `.doco-cd.yaml`

```yaml
# yaml-language-server: $schema=https://doco.cd/latest/schemas/deploy.schema.json
name: doco-cd
working_dir: doco-cd
webhook_filter: "^refs/heads/main$"
compose_files:
  - compose.yaml
---
working_dir: stacks/
webhook_filter: "^refs/heads/main$"
auto_discovery:
  enabled: true
  depth: 1
  delete: true
env_files:
  - ../global.sops.env
```

## `.github/dependabot.yaml`

```yaml
version: 2
updates:
  - package-ecosystem: "docker-compose"
    directories:
      - "/stacks/*"
      - "/doco-cd"
    schedule:
      interval: "daily"
      time: "18:00"
      timezone: "Europe/Warsaw"
    open-pull-requests-limit: 10
    commit-message:
      prefix: "chore(deps)"
    groups:
      immich:
        patterns:
          - "ghcr.io/immich-app/immich-*"
    ignore:
      - dependency-name: "*postgres*"
      - dependency-name: "*pgvecto*"
      - dependency-name: "*vectorchord*"
      - dependency-name: "*redis*"
      - dependency-name: "*valkey*"
      - dependency-name: "*meilisearch*"
      - dependency-name: "*karakeep-chrome*"
```

## `.github/workflows/bump-version.yml`

```yaml
name: Bump Container Image Version

on:
  workflow_dispatch:
    inputs:
      file:
        description: "Ścieżka do pliku compose (np. stacks/backrest/compose.yaml)"
        required: true
        type: string
      image:
        description: "Nazwa obrazu bez tagu (np. garethgeorge/backrest)"
        required: true
        type: string
      version:
        description: "Nowy tag wersji (np. v1.15.0 lub 0.140.1)"
        required: true
        type: string

permissions:
  contents: write

jobs:
  bump:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout repository
        uses: actions/checkout@v5

      - name: Validate target file
        env:
          TARGET_FILE: ${{ inputs.file }}
        run: |
          if [[ "$TARGET_FILE" == *".."* ]] || [[ ! -f "$TARGET_FILE" ]]; then
            echo "Błąd: nieprawidłowa lub nieistniejąca ścieżka: $TARGET_FILE"
            exit 1
          fi

      - name: Update image tag in compose file
        env:
          TARGET_FILE: ${{ inputs.file }}
          TARGET_IMAGE: ${{ inputs.image }}
          NEW_VERSION: ${{ inputs.version }}
        run: |
          # Podmienia wyłącznie tag po dwukropku dla wskazanego obrazu
          sed -i -E "s|(image:[[:space:]]*['\"]?${TARGET_IMAGE}):[^[:space:]'\"#]+|\1:${NEW_VERSION}|g" "${TARGET_FILE}"
          git diff "${TARGET_FILE}"

      - name: Commit and push change
        env:
          TARGET_FILE: ${{ inputs.file }}
          NEW_VERSION: ${{ inputs.version }}
        run: |
          if git diff --quiet; then
            echo "Brak zmian — obraz ma już wersję ${NEW_VERSION} lub nie znaleziono pasującej linii."
            exit 0
          fi
          git config user.name "argus-bot[bot]"
          git config user.email "github-actions[bot]@users.noreply.github.com"
          git add "${TARGET_FILE}"
          git commit -m "chore(${TARGET_FILE%/*}): bump to ${NEW_VERSION}"
          git push
```

## `.github/workflows/dependabot-ai-review.yaml`

````yaml
name: AI Breaking Changes Review

on:
  pull_request:
    types: [opened, synchronize, reopened]

permissions:
  contents: read
  pull-requests: write

jobs:
  ai-review:
    if: github.actor == 'dependabot[bot]'
    runs-on: ubuntu-latest

    steps:
      - name: Checkout repository
        uses: actions/checkout@v5
        with:
          fetch-depth: 0

      - name: Analyze PR with DeepSeek
        id: review
        env:
          DEEPSEEK_API_KEY: ${{ secrets.DEEPSEEK_API_KEY }}
          PR_TITLE: ${{ github.event.pull_request.title }}
          PR_BODY: ${{ github.event.pull_request.body }}
          BASE_REF: ${{ github.base_ref }}
        run: |
          python3 - << 'EOF'
          import difflib, json, os, re, subprocess, sys, urllib.request
          from pathlib import Path

          api_key = os.environ.get("DEEPSEEK_API_KEY", "").strip()
          if not api_key:
              print("BŁĄD: Brak DEEPSEEK_API_KEY (dodaj go w Settings -> Secrets -> Dependabot).")
              sys.exit(1)

          base_ref = os.environ["BASE_REF"]
          diff = subprocess.check_output(
              ["git", "diff", f"origin/{base_ref}...HEAD"], text=True
          )
          changed_files = subprocess.check_output(
              ["git", "diff", "--name-only", f"origin/{base_ref}...HEAD"], text=True
          ).splitlines()

          # Mapa aplikacji wymagających porównania oficjalnego compose upstream
          UPSTREAM_APPS = {
              "immich": {
                  "image": "ghcr.io/immich-app/immich-server",
                  "url": "https://github.com/immich-app/immich/releases/download/v{ver}/docker-compose.yml",
              },
              "karakeep": {
                  "image": "ghcr.io/karakeep-app/karakeep",
                  "url": "https://raw.githubusercontent.com/karakeep-app/karakeep/refs/tags/v{ver}/docker/docker-compose.yml",
              },
              "paperless": {
                  "image": "ghcr.io/paperless-ngx/paperless-ngx",
                  "url": "https://raw.githubusercontent.com/paperless-ngx/paperless-ngx/refs/tags/v{ver}/docker/compose/docker-compose.postgres.yml",
              },
          }

          def fetch_text(url):
              req = urllib.request.Request(url, headers={"User-Agent": "github-actions-ai-review"})
              with urllib.request.urlopen(req, timeout=30) as r:
                  return r.read().decode("utf-8", errors="ignore")

          upstream_diff_text = ""
          upstream_note = ""

          for app, cfg in UPSTREAM_APPS.items():
              if any(f.startswith(f"stacks/{app}/") for f in changed_files):
                  img_esc = re.escape(cfg["image"])
                  old_m = re.search(rf"^-.*{img_esc}:v?([0-9][^\s\"'@]*)", diff, re.M)
                  new_m = re.search(rf"^\+.*{img_esc}:v?([0-9][^\s\"'@]*)", diff, re.M)
                  if old_m and new_m:
                      old_v, new_v = old_m.group(1), new_m.group(1)
                      try:
                          old_yml = fetch_text(cfg["url"].format(ver=old_v)).splitlines(keepends=True)
                          new_yml = fetch_text(cfg["url"].format(ver=new_v)).splitlines(keepends=True)
                          udiff = "".join(difflib.unified_diff(
                              old_yml, new_yml,
                              fromfile=f"upstream/{app}-v{old_v}.yml",
                              tofile=f"upstream/{app}-v{new_v}.yml",
                          ))
                          if udiff.strip():
                              upstream_diff_text = udiff[:10000]
                              upstream_note = f"UWAGA: Oficjalny compose upstream dla {app} ZMIENIŁ SIĘ między v{old_v} a v{new_v}."
                          else:
                              upstream_note = f"Oficjalny compose upstream dla {app} NIE uległ żadnym zmianom między v{old_v} a v{new_v}."
                      except Exception as e:
                          upstream_note = f"Nie udało się pobrać oficjalnego compose upstream dla {app} (v{old_v} -> v{new_v}): {e}"

          # Zbierz jawne pliki z katalogów dotkniętych przez PR
          stack_dirs = {Path(f).parent for f in changed_files if Path(f).parent != Path(".")}
          context_files = []
          for d in sorted(stack_dirs):
              if not d.exists():
                  continue
              for p in sorted(d.iterdir()):
                  if not p.is_file():
                      continue
                  name = p.name.lower()
                  if "sops" in name or "secret" in name:
                      continue
                  if name.endswith((".yml", ".yaml", ".env")):
                      content = p.read_text(errors="ignore")[:8000]
                      context_files.append(f"### Plik: {p}\n```yaml\n{content}\n```")

          prompt = f"""Jesteś inżynierem DevOps sprawdzającym Pull Request z aktualizacją obrazu Docker w homelabie GitOps (Docker Compose + Doco-CD).
          Przeanalizuj poniższy diff, opis PR (Release Notes), aktualne pliki stacka oraz ewentualny diff oficjalnego compose z repozytorium twórców.

          TYTUŁ PR: {os.environ['PR_TITLE']}

          OPIS PR / RELEASE NOTES:
          {os.environ.get('PR_BODY', '')[:12000]}

          DIFF PR:
          {diff[:6000]}

          STATUS OFICJALNEGO COMPOSE UPSTREAM:
          {upstream_note or "Nie dotyczy (prosty stack)."}

          DIFF OFICJALNEGO COMPOSE UPSTREAM:
          {upstream_diff_text or "Brak zmian."}

          KONTEKST STACKA:
          {"".join(context_files)[:12000]}

          Zwróć WYŁĄCZNIE poprawny obiekt JSON w strukturze:
          {{
            "safe_to_merge": true/false,
            "risk_level": "LOW" | "MEDIUM" | "HIGH",
            "summary": "Krótkie podsumowanie zmian po polsku (2-3 zdania)",
            "breaking_changes": ["lista wykrytych breaking changes lub pusta lista"],
            "required_actions": ["konkretne zmiany do dopisania w compose.yaml/.env lub kroki migracji, albo pusta lista"]
          }}
          Zasady:
          - Jeśli oficjalny compose upstream zmienił obrazy pomocnicze (Postgres, VectorChord, Valkey/Redis, Meilisearch), wolumeny, porty lub zmienne środowiskowe -> opisz to w required_actions i ustaw safe_to_merge: false.
          - Jeśli aktualizacja to major version lub w Release Notes są breaking changes / migracje bazy -> ustaw safe_to_merge: false.
          - Jeśli brakuje Release Notes dla dużej zmiany (minor/major) -> ustaw risk_level: MEDIUM i safe_to_merge: false.
          """

          req = urllib.request.Request(
              "https://api.deepseek.com/chat/completions",
              data=json.dumps({
                  "model": "deepseek-chat",
                  "response_format": {"type": "json_object"},
                  "temperature": 0.1,
                  "messages": [{"role": "user", "content": prompt}],
              }).encode("utf-8"),
              headers={
                  "Authorization": f"Bearer {api_key}",
                  "Content-Type": "application/json",
              },
          )

          with urllib.request.urlopen(req, timeout=60) as resp:
              data = json.loads(resp.read().decode("utf-8"))

          result = json.loads(data["choices"][0]["message"]["content"])
          safe = result.get("safe_to_merge", False)
          risk = result.get("risk_level", "HIGH")
          icon = "✅" if safe else "⚠️"

          lines = [
              f"## {icon} DeepSeek AI Review — Ryzyko: `{risk}`",
              "",
              result.get("summary", ""),
          ]
          if upstream_note:
              lines += ["", f"> **Upstream Compose:** {upstream_note}"]
          if result.get("breaking_changes"):
              lines += ["", "### 🚨 Wykryte Breaking Changes"] + [f"- {x}" for x in result["breaking_changes"]]
          if result.get("required_actions"):
              lines += ["", "### 🛠️ Wymagane działania"] + [f"- {x}" for x in result["required_actions"]]
          if upstream_diff_text:
              lines += [
                  "",
                  "<details><summary>📄 Zobacz diff oficjalnego compose upstream</summary>",
                  "",
                  "```diff",
                  upstream_diff_text,
                  "```",
                  "</details>",
              ]

          Path("ai_comment.md").write_text("\n".join(lines), encoding="utf-8")
          with open(os.environ["GITHUB_OUTPUT"], "a") as out:
              out.write(f"safe={'true' if safe else 'false'}\n")
          EOF

      - name: Post PR comment
        if: always() && hashFiles('ai_comment.md') != ''
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          PR_URL: ${{ github.event.pull_request.html_url }}
        run: gh pr comment "$PR_URL" --body-file ai_comment.md

      - name: Enforce safety gate
        if: steps.review.outputs.safe != 'true'
        run: |
          echo "AI oznaczyło aktualizację jako wymagającą ręcznej weryfikacji."
          exit 1
````

## `.github/workflows/update-context.yml`

```yaml
name: Update REPO_CONTEXT.md

on:
  push:
    branches:
      - main
    paths:
      - "stacks/**"
      - "doco-cd/**"
      - ".doco-cd.yaml"
      - ".doco-cd.yml"
      - ".github/dependabot.yml"
      - "scripts/gen-repo-context.py"
  workflow_dispatch:

permissions:
  contents: write

jobs:
  update-context:
    runs-on: ubuntu-latest
    steps:
      - name: Pobierz repozytorium
        uses: actions/checkout@v4

      - name: Uruchom generator REPO_CONTEXT.md
        run: python3 scripts/gen-repo-context.py

      - name: Zatwierdź i wypchnij zmiany (jeśli plik się zmienił)
        run: |
          if git diff --quiet -- REPO_CONTEXT.md && [ -z "$(git status --porcelain REPO_CONTEXT.md)" ]; then
            echo "Brak zmian w REPO_CONTEXT.md — pomijam commit."
            exit 0
          fi

          git config user.name "github-actions[bot]"
          git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
          git add REPO_CONTEXT.md
          git commit -m "chore(docs): update REPO_CONTEXT.md [skip ci]"
          git push
```

## `.github/workflows/update-docs.yml`

```yaml
name: Update Backup Docs

on:
  push:
    branches: [main]
    paths:
      - "stacks/*/compose.yaml"
      - "stacks/*/*.env"
      - "doco-cd/compose.yaml"
      - "scripts/gen-docs.py"
      - ".github/workflows/update-docs.yml"
  pull_request:
    branches: [main]
    paths:
      - "stacks/*/compose.yaml"
      - "stacks/*/*.env"
      - "doco-cd/compose.yaml"
      - "scripts/gen-docs.py"
      - ".github/workflows/update-docs.yml"
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: update-docs-${{ github.ref }}
  cancel-in-progress: false

jobs:
  docs:
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"

      - name: Install PyYAML
        run: pip install --quiet pyyaml

      - name: Generate and validate BACKUPS.md
        run: python3 scripts/gen-docs.py

      - name: Commit updated BACKUPS.md
        if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'
        run: |
          git add BACKUPS.md
          if git diff --cached --quiet; then
            echo "Brak zmian w BACKUPS.md"
            exit 0
          fi
          git config user.name "github-actions[bot]"
          git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
          git commit -m "docs: regenerate BACKUPS.md [skip ci]"
          git push
```

## `.gitleaks.toml`

```toml
[extend]
useDefault = true

[[allowlists]]
description = "Ignoruj wyłącznie poprawne szyfrogramy SOPS"
regexes = [
  '''ENC\[AES256_GCM,data:[^\]]+\]'''
]
```

## `.pre-commit-config.yaml`

```yaml
repos:
  - repo: local
    hooks:
      - id: gitleaks
        name: Gitleaks (wykrywanie jawnych sekretów)
        entry: bash -c 'export PATH="$PATH:/home/linuxbrew/.linuxbrew/bin:$HOME/.local/bin"; cfg=".gitleaks.toml"; [ -f "$HOME/.config/gitleaks/personal.toml" ] && cfg="$HOME/.config/gitleaks/personal.toml"; exec gitleaks git --pre-commit --redact --staged --verbose --config "$cfg"'
        language: system
        pass_filenames: false

      - id: check-encrypted
        name: Weryfikacja szyfrowania SOPS
        entry: scripts/check-encrypted.sh
        language: script
```

## `doco-cd/compose.yaml`

```yaml
services:
  doco-cd:
    image: ghcr.io/kimdre/doco-cd:0.146.0
    container_name: doco-cd
    restart: unless-stopped
    
    environment:
      TZ: Europe/Warsaw
      LOG_LEVEL: info
      SELF_UPDATE_ENABLED: "true"
      SELF_UPDATE_STRATEGY: auto
      POLL_CONFIG: |
        - url: https://github.com/thorrin-pl/hyperion-stacks.git
          reference: refs/heads/main
          interval: 30m
      SOPS_AGE_KEY_FILE: /secrets/age.key
      WEBHOOK_SECRET_FILE: /run/secrets/webhook_secret
    
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - data:/data
      - /volume1/.secrets/doco-cd:/secrets:ro

    secrets:
      - webhook_secret
    
    healthcheck:
      interval: 10s
      timeout: 5s
      start_period: 15s
      retries: 3

    networks:
      tunnel:
        aliases:
          - doco-cd

secrets:
  webhook_secret:
    file: ./webhook_secret.sops.secret

volumes:
  data:

networks:
  tunnel:
    external: true
```

## `stacks/backrest/compose.yml`

```yaml
name: backrest

services:
  backrest:
    image: ghcr.io/garethgeorge/backrest:v1.15.1
    container_name: backrest
    restart: always
    security_opt: [ no-new-privileges:true ]
    x-backup: { strategy: none }

    # Sztywny limit na poziomie Dockera – kontener nigdy nie weźmie więcej niż 80% jednego rdzenia (40% całego Celerona J4005)
    cpus: 0.8

    networks:
      - proxy
    # ports:
    #   - "9898:9898"

    environment:
      TZ: ${TZ:-Europe/Warsaw}
      BACKREST_DATA: /data
      BACKREST_CONFIG: /config/config.json
      XDG_CACHE_HOME: /cache
      GOMAXPROCS: 1 # Zmusza zarówno Backrest, jak i wywoływany przez niego 'restic' do używania 1 wątku

    volumes:
      - data:/data
      - config:/config
      - cache:/cache

      # katalogi do backupu
      - /volume1/home:/backup/home:ro
      - /volume1/photos:/backup/photos:ro
      - /volume1/Backup:/backup/Backup:ro
  
    secrets:
      - b2_apps_pass
      - b2_apps_id
      - b2_apps_key
      - b2_photos_pass
      - b2_photos_id
      - b2_photos_key

    labels:
      traefik.enable: "true"
      traefik.docker.network: proxy
      traefik.http.routers.backrest.rule: Host(`backrest.${DOMAIN_NAME}`)
      traefik.http.routers.backrest.entrypoints: websecure
      traefik.http.routers.backrest.tls.certresolver: letsencrypt
      traefik.http.services.backrest.loadbalancer.server.port: "9898"

      homepage.group: core
      homepage.name: backrest
      homepage.icon: sh-backrest
      homepage.href: https://backrest.${DOMAIN_NAME}
      homepage.description: Backup tool

volumes:
  data:
  config:
  cache:

networks:
  proxy:
    external: true

secrets:
  b2_apps_pass:
    file: ./b2_apps_pass.sops.secret
  b2_apps_id:
    file: ./b2_apps_id.sops.secret
  b2_apps_key:
    file: ./b2_apps_key.sops.secret
  b2_photos_pass:
    file: ./b2_photos_pass.sops.secret
  b2_photos_id:
    file: ./b2_photos_id.sops.secret
  b2_photos_key:
    file: ./b2_photos_key.sops.secret
```

## `stacks/cloudflared/compose.yaml`

```yaml
name: cloudflared

services:
  cloudflared:
    image: cloudflare/cloudflared:2026.12.2
    container_name: cloudflared
    restart: unless-stopped
    command: tunnel --no-autoupdate run
    security_opt: [ no-new-privileges:true ]
    x-backup: { strategy: none }

    environment:
      TUNNEL_TOKEN_FILE: /run/secrets/tunnel_token
    
    secrets:
      - tunnel_token
    
    networks:
      - tunnel
    
    mem_limit: 64m

secrets:
  tunnel_token:
    file: ./tunnel_token.sops.secret

networks:
  tunnel:
    external: true
```

## `stacks/docker-proxy/compose.yaml`

```yaml
name: hyperion-docker-proxy

services:

  docker-proxy:
    image: lscr.io/linuxserver/socket-proxy:3.4.9-r0-ls109
    container_name: hyperion-docker-proxy
    restart: unless-stopped
    security_opt: [ no-new-privileges:true ]
    x-backup: { strategy: none }

    environment:
      - CONTAINERS=1
      - POST=0
    
    ports:
      - "10.10.10.1:2375:2375"
    
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    
    mem_limit: 64m
```

## `stacks/dozzle-agent/compose.yaml`

```yaml
services:
  dozzle-agent:
    image: amir20/dozzle:v11.6.7
    container_name: dozzle-agent
    command: agent
    security_opt: [ no-new-privileges:true ]
    x-backup: { strategy: none }
    
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    
    ports:
      - 7007:7007
```

## `stacks/files-nginx/compose.yaml`

```yaml
services:
  nginx:
    image: nginx:latest
    container_name: files-nginx
    restart: unless-stopped
    security_opt: [ no-new-privileges:true ]
    x-backup: { strategy: none }

    configs:
      - source: default_config
        target: /etc/nginx/conf.d/default.conf
    
    volumes:
      - /volume1/logos:/data:ro # folder z udostępnianymi plikami
    
    networks:
      - proxy
    # ports:
    #   - "3000:80"
    
    labels:
      traefik.enable: "true"
      traefik.docker.network: proxy
      traefik.http.routers.files.rule: Host(`files.${DOMAIN_NAME}`)
      traefik.http.routers.files.entrypoints: websecure
      traefik.http.routers.files.tls.certresolver: letsencrypt
      traefik.http.services.files.loadbalancer.server.port: 80
    
      homepage.group: tools
      homepage.name: files
      homepage.icon: files
      homepage.href: https://files.${DOMAIN_NAME}
      homepage.description: https files hosting

networks:
  proxy:
    external: true

configs:
  default_config:
    content: |
      server {
        listen *:80;
        server_name files.${DOMAIN_NAME} www.files.${DOMAIN_NAME};

        root /data;
        autoindex on;
      }
```

## `stacks/ps3netsrv/compose.yaml`

```yaml
name: ps3netsrv

services:
  ps3netsrv:
    image: shawly/ps3netsrv:latest
    container_name: ps3netsrv
    restart: unless-stopped
    security_opt: [ no-new-privileges:true ]
    tty: true
    cpus: 1.0
    mem_limit: 256m
    x-backup: { strategy: none }

    environment:
      TZ: ${TZ:-Europe/Warsaw}
      # Dopasuj do UID/GID właściciela plików na Asustorze (często 1000:100)
      # PUID: 1000
      # PGID: 100
      # Opcjonalnie: ogranicz dostęp tylko do IP konsoli PS3 (np. 10.0.20.50 lub podsieci 10.0.20.*)
      # PS3NETSRV_WHITELIST: "10.0.20.*"
      # Opcjonalnie: odkomentuj, jeśli masz ogromną bibliotekę i healthcheck ma sprawdzać tylko port
      # PS3NETSRV_SKIP_CHECKS: "true"
    
    ports:
      - "38008:38008/tcp" # ps3netsrv używa surowego TCP (nie HTTP), więc nie przepuszczasz go przez Traefika
    
    volumes:
      - /volume1/games/PS3:/games:ro
```

## `stacks/traefik/compose.yaml`

```yaml
name: traefik

services:
  traefik:
    image: traefik:v3.8.3
    container_name: traefik
    restart: always
    security_opt: [ no-new-privileges:true ]
    x-backup: { strategy: none }

    environment:
      TZ: ${TZ:-Europe/Warsaw}
      CF_DNS_API_TOKEN_FILE: /run/secrets/cf_dns_api_token

    secrets:
      - cf_dns_api_token

    ports:
      - "80:80"
      - "443:443/tcp"   # HTTP/1.1 i HTTP/2
      - "443:443/udp"   # wymagane przez HTTP/3 (QUIC)
      # - "8880:8880"   # potrzebne tylko, jeśli cloudflared działa poza siecią Dockera

    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - certs:/var/traefik/certs

    configs:
      - source: traefik_static
        target: /etc/traefik/traefik.yml

    healthcheck:
      test: ["CMD", "traefik", "healthcheck", "--ping"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 10s
      start_interval: 2s

    networks:
      - proxy
      - tunnel

    extra_hosts:
      - "host.docker.internal:host-gateway" # wymagane na Linuksie dla host.docker.internal

    labels:
      traefik.enable: "true"
      traefik.docker.network: proxy

      # Middleware: headers
      traefik.http.middlewares.headers.headers.browserXssFilter: "true"
      traefik.http.middlewares.headers.headers.contentTypeNosniff: "true"
      traefik.http.middlewares.headers.headers.forceSTSHeader: "true"
      traefik.http.middlewares.headers.headers.stsSeconds: "15552000"
      traefik.http.middlewares.headers.headers.stsIncludeSubdomains: "true"
      traefik.http.middlewares.headers.headers.stsPreload: "true"
      traefik.http.middlewares.headers.headers.referrerPolicy: "strict-origin-when-cross-origin"
      traefik.http.middlewares.headers.headers.permissionsPolicy: "camera=(), microphone=(), geolocation=()"
      traefik.http.middlewares.headers.headers.frameDeny: "true"

      # Middleware: compression
      traefik.http.middlewares.compression.compress: "true"

      # Middleware: default-chain
      traefik.http.middlewares.default-chain.chain.middlewares: "headers@docker,compression@docker"

      # Dashboard
      traefik.http.routers.traefik.rule: Host(`traefik.hyperion.${DOMAIN_NAME}`)
      traefik.http.routers.traefik.entrypoints: websecure
      traefik.http.routers.traefik.service: api@internal
      traefik.http.routers.traefik.tls: "true"
      traefik.http.routers.traefik.tls.certresolver: letsencrypt
      traefik.http.routers.traefik.tls.domains[0].main: ${DOMAIN_NAME}
      traefik.http.routers.traefik.tls.domains[0].sans: "*.${DOMAIN_NAME},*.hyperion.${DOMAIN_NAME}"

      # Homepage
      homepage.group: core
      homepage.name: Traefik (hyperion)
      homepage.icon: traefik
      homepage.href: https://traefik.hyperion.${DOMAIN_NAME}
      homepage.description: Reverse Proxy

      # ADM
      traefik.http.routers.adm.rule: "Host(`adm.${DOMAIN_NAME}`) || Host(`hyperion.${DOMAIN_NAME}`)"
      traefik.http.routers.adm.entrypoints: websecure
      traefik.http.routers.adm.tls.certresolver: letsencrypt
      traefik.http.services.adm.loadbalancer.server.url: http://host.docker.internal:8080 

networks:
  proxy:
    external: true
  tunnel:
    external: true

volumes:
  certs:

secrets:
  cf_dns_api_token:
    file: ./cf_dns_api_token.sops.secret

configs:
  traefik_static:
    content: |
      global:
        checkNewVersion: false
        sendAnonymousUsage: false

      api:
        dashboard: true
        insecure: false
        debug: false
        disableDashboardAd: true

      ping: {}

      log:
        level: INFO

      accessLog:
        bufferingSize: 100

      entryPoints:
        web:
          address: ":80"
          http:
            redirections:
              entryPoint:
                to: websecure
                scheme: https
                permanent: true
        websecure:
          address: ":443"
          http3: {}
          http:
            aliasHeadersStrategy: delete
            middlewares:
              - default-chain@docker
        cloudflared:
          address: ":8880"

      providers:
        docker:
          endpoint: "unix:///var/run/docker.sock"
          exposedByDefault: false
          network: proxy

      serversTransport:
        insecureSkipVerify: true

      certificatesResolvers:
        letsencrypt:
          acme:
            email: ${EMAIL}
            storage: /var/traefik/certs/acme.json
            keyType: EC256
            dnsChallenge:
              provider: cloudflare
              resolvers:
                - "1.1.1.1:53"
                - "8.8.8.8:53"
```
