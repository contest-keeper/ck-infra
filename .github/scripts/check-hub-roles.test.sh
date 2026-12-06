#!/usr/bin/env bash
# The Hub's identity must hold no role on the Key Vault: the vault keeps the Forge update signing key, and the
# Hub is the internet-facing part. It may read its own secrets, each by a role on that secret alone. Run from the
# repository root.
set -uo pipefail
tf=infra/azure
failed=0

# Every role assignment block whose principal is the Hub identity, with its scope line.
scopes=$(awk '
  /^resource "azurerm_role_assignment"/ { inblock=1; scope=""; hub=0 }
  inblock && /scope[[:space:]]*=/ { scope=$0 }
  inblock && /principal_id[[:space:]]*=[[:space:]]*azurerm_user_assigned_identity\.hub\.principal_id/ { hub=1 }
  inblock && /^}/ { if (hub) print scope; inblock=0 }
' "$tf"/*.tf)

if grep -q "azurerm_key_vault\." <<< "$scopes"; then
  echo "FAIL: the Hub identity has a role on the Key Vault"; failed=1
fi
# It may read its own secrets (secrets.tf), one role per secret, and no other: not the Forge key.
own='azurerm_key_vault_secret\.(config_signing_key|ingress|mail_key)\['
foreign=$(grep "azurerm_key_vault_secret" <<< "$scopes" | grep -vE "$own")
if [ -n "$foreign" ]; then
  echo "FAIL: the Hub identity has a role on a secret that is not its own"; failed=1
fi
# The check must see the Hub's other roles, or it proves nothing.
if ! grep -q "azurerm_storage_container.recordings" <<< "$scopes"; then
  echo "FAIL: the scan did not find the Hub's recordings role (test is broken)"; failed=1
fi
[ "$failed" = 0 ] && echo "check-hub-roles: ok"
exit "$failed"
