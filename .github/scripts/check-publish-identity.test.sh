#!/usr/bin/env bash
# The publish workflow signs in with an upload-only identity when one exists. Run from the repository root.
set -uo pipefail
failed=0
fail() { echo "FAIL: $1"; failed=1; }
b=infra/azure/bootstrap.sh
w=.github/workflows/publish-download.yml

bash -n "$b" || fail "bootstrap.sh does not parse"
grep -q 'publish_app="ck-publish-' "$b" || fail "bootstrap.sh makes no ck-publish identity"
# Its roles are exactly these two. A Contributor here would give the publish job the whole group.
roles=$(grep -A1 'for role in .*"Reader"' "$b" | head -1)
case "$roles" in *'"Storage Blob Data Contributor" "Reader"; do'*) ;; *) fail "publish roles are not Blob Data Contributor and Reader: $roles" ;; esac
# Only ck-forge calls publish-download.yml; no other repository may mint this identity.
grep -q '^publish_repos=("ck-forge")$' "$b" || fail "publish_repos is not just ck-forge"
# The workflow prefers the publish identity and falls back to the deploy one, so a setup without it keeps working.
grep -q "vars\[format('AZURE_PUBLISH_CLIENT_ID_{0}'" "$w" || fail "publish-download.yml does not prefer the publish identity"
grep -q "|| vars\[format('AZURE_CLIENT_ID_{0}'" "$w" || fail "publish-download.yml has no fallback to the deploy identity"

[ "$failed" = 0 ] && echo "check-publish-identity: ok"
exit "$failed"
