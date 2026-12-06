#!/usr/bin/env bash
# The Hub app must not wait for the mail verification: a failed verification would block every deploy and rollback.
# It must still wait for its roles. Only active (not commented) entries of its depends_on list count.
# Run from the repository root.
set -uo pipefail

# Active entries of the Hub's depends_on list, one per line.
hub_dependencies() {
  awk '
    /^resource "azurerm_container_app" "hub"/ { in_hub = 1 }
    in_hub && /^}/ { in_hub = 0 }
    in_hub && /^[[:space:]]*depends_on[[:space:]]*=[[:space:]]*\[/ { in_list = 1; next }
    in_list && /\]/ { in_list = 0 }
    in_list { sub(/#.*/, ""); gsub(/[[:space:]]|,/, ""); if (length($0)) print }
  ' "$1"
}

failed=0
check() { # check <file> -> prints problems, returns 1 when there are any
  local deps problems=0
  deps=$(hub_dependencies "$1")
  if [ -z "$deps" ]; then echo "FAIL: no active depends_on entries found for the Hub app"; return 1; fi
  if grep -qE "email_domain_association|mail_verification" <<< "$deps"; then echo "FAIL: the Hub app depends on the mail verification"; problems=1; fi
  if ! grep -qx "time_sleep.hub_roles" <<< "$deps"; then echo "FAIL: the Hub app no longer waits for its roles"; problems=1; fi
  return $problems
}

check infra/azure/main.tf || failed=1

# Self-test: the rule must catch its own bad cases.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
expect() { # expect <ok|fail> <label>
  if check "$tmp/main.tf" > /dev/null; then got=ok; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL (self-test) $2: expected $1, got $got"; failed=1; }
}
printf 'resource "azurerm_container_app" "hub" {\n  depends_on = [\n    time_sleep.hub_roles,\n  ]\n}\n' > "$tmp/main.tf"
expect ok "good list"
printf 'resource "azurerm_container_app" "hub" {\n  depends_on = [\n    # time_sleep.hub_roles,\n  ]\n}\n' > "$tmp/main.tf"
expect fail "commented-out roles"
printf 'resource "azurerm_container_app" "hub" {\n  depends_on = [\n    time_sleep.hub_roles,\n    # a\n    # b\n    # c\n    # d\n    # e\n    # f\n    azurerm_communication_service_email_domain_association.mail,\n  ]\n}\n' > "$tmp/main.tf"
expect fail "mail entry beyond a short window"

[ "$failed" = 0 ] && echo "check-hub-order: ok"
exit "$failed"
