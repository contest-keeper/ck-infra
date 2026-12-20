#!/usr/bin/env bash
# deploy.yml declares only the secrets it uses. The Neon key went with the move to Cosmos DB; no caller passes it
# (ck-hub develop.yml and production.yml were checked). Run from the repository root.
set -uo pipefail
f=.github/workflows/deploy.yml
declared=$(awk '/^    secrets:/ { on=1; next } on && /^[a-z]/ { exit } on && /^      [A-Za-z0-9_]+:/ { gsub(/[: ]/, ""); print }' "$f" | sort | tr '\n' ' ')
want="cloudflare_token codeforces_key codeforces_secret config_signing_key hub_origin_cert_pem hub_origin_key_pem registry_token "
if [ "$declared" != "$want" ]; then
  echo "FAIL: deploy.yml declares secrets '${declared}', expected '${want}'"
  exit 1
fi
echo "check-deploy-secrets: ok"
