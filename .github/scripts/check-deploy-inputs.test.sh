#!/usr/bin/env bash
# Runs check-deploy-inputs.sh against good and hostile inputs. Run from the repository root.
set -uo pipefail
script="$(dirname "$0")/check-deploy-inputs.sh"
failed=0

# run <expect: ok|fail> <label> VAR=value...
run() {
  local expect="$1" label="$2"; shift 2
  if env -i PATH="$PATH" "$@" bash "$script" > /dev/null 2>&1; then got=ok; else got=fail; fi
  if [ "$got" != "$expect" ]; then echo "FAIL: $label (expected $expect, got $got)"; failed=1; fi
}

keys=(HAS_SIGNING_KEY=true HAS_REGISTRY_TOKEN=true)
prod=(ENVIRONMENT=production "${keys[@]}" TF_VAR_custom_domain=hub.example.org
  TF_VAR_mail_domain=mail.example.org TF_VAR_cloudflare_zone_id=0123456789abcdef0123456789abcdef
  TF_VAR_alert_email=ops@example.org)

run ok   "develop sha tag"            "${keys[@]}" ENVIRONMENT=develop IMAGE_TAG=sha-0123456789ab
run ok   "production release"         "${prod[@]}" IMAGE_TAG=0.2.0
run ok   "production prerelease"      "${prod[@]}" IMAGE_TAG=1.0.0-rc.1
run ok   "production prerelease dash" "${prod[@]}" IMAGE_TAG=1.0.0-rc-1
run fail "production sha tag"         "${prod[@]}" IMAGE_TAG=sha-0123456789ab
run fail "production develop tag"     "${prod[@]}" IMAGE_TAG=develop
run fail "empty tag"                  "${keys[@]}" ENVIRONMENT=develop IMAGE_TAG=
# shellcheck disable=SC2016 # the hostile values are meant to stay literal
run fail "command substitution"       "${keys[@]}" ENVIRONMENT=develop 'IMAGE_TAG=$(id)'
# shellcheck disable=SC2016
run fail "backtick"                   "${keys[@]}" ENVIRONMENT=develop 'IMAGE_TAG=`id`'
run fail "quote and semicolon"        "${keys[@]}" ENVIRONMENT=develop 'IMAGE_TAG=x"; echo pwned; "'
run fail "space"                      "${keys[@]}" ENVIRONMENT=develop 'IMAGE_TAG=a b'
run fail "newline"                    "${keys[@]}" ENVIRONMENT=develop "IMAGE_TAG=$(printf 'a\nb')"
run fail "too long"                   "${keys[@]}" ENVIRONMENT=develop "IMAGE_TAG=$(printf 'a%.0s' $(seq 1 129))"
run fail "develop without key"          "${keys[@]}" ENVIRONMENT=develop IMAGE_TAG=sha-0123456789ab HAS_SIGNING_KEY=false
run fail "develop without registry token" "${keys[@]}" ENVIRONMENT=develop IMAGE_TAG=sha-0123456789ab HAS_REGISTRY_TOKEN=false
run fail "production without key"     "${prod[@]}" IMAGE_TAG=0.2.0 HAS_SIGNING_KEY=false
run fail "production without domain"  "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_custom_domain=
run fail "production without mail"    "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_mail_domain=
run fail "production without zone"    "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_cloudflare_zone_id=
run ok   "production without alert address" "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_alert_email=
run fail "behind cloudflare without its certificate" "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_hub_behind_cloudflare=true HAS_ORIGIN_CERT=false
run ok   "behind cloudflare with its certificate" "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_hub_behind_cloudflare=true HAS_ORIGIN_CERT=true
run ok   "behind cloudflare, older deploy.yml" "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_hub_behind_cloudflare=true
run ok   "no cloudflare, no certificate" "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_hub_behind_cloudflare=false HAS_ORIGIN_CERT=false
# It deploys, but says so: a silent pass would hide that production has no alerts.
out=$(env -i PATH="$PATH" "${prod[@]}" IMAGE_TAG=0.2.0 TF_VAR_alert_email= bash "$script" 2>&1)
if ! grep -q "ALERT_EMAIL not set: production alerts are off" <<< "$out"; then
  echo "FAIL: production without an alert address does not warn"; failed=1
fi
out=$(env -i PATH="$PATH" "${prod[@]}" IMAGE_TAG=0.2.0 bash "$script" 2>&1)
if grep -q "ALERT_EMAIL not set" <<< "$out"; then
  echo "FAIL: production with an alert address warns"; failed=1
fi

[ "$failed" = 0 ] && echo "check-deploy-inputs: all cases passed"
exit "$failed"
