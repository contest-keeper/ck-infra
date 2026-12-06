#!/usr/bin/env bash
# The Hub app must not wait for the mail verification: a failed verification would block every deploy and rollback.
# Run from the repository root.
set -uo pipefail
block=$(awk '/^resource "azurerm_container_app" "hub"/ { on=1 } on { print } on && /^}/ { exit }' infra/azure/main.tf)
failed=0
if [ -z "$block" ]; then echo "FAIL: the hub resource was not found (test is broken)"; failed=1; fi
if grep -q "depends_on" <<< "$block" && grep -A6 "depends_on" <<< "$block" | grep -q "email_domain_association\|mail_verification"; then
  echo "FAIL: the Hub app depends on the mail verification"; failed=1
fi
if ! grep -q "time_sleep.hub_roles" <<< "$block"; then echo "FAIL: the Hub app no longer waits for its roles"; failed=1; fi
[ "$failed" = 0 ] && echo "check-hub-order: ok"
exit "$failed"
