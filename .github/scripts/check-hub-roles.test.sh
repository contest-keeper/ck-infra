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
own='azurerm_key_vault_secret\.(config_signing_key|ingress|mail_key|contest_mode_token)\[|azurerm_key_vault_secret\.secret_key\.'
foreign=$(grep "azurerm_key_vault_secret" <<< "$scopes" | grep -vE "$own")
if [ -n "$foreign" ]; then
  echo "FAIL: the Hub identity has a role on a secret that is not its own"; failed=1
fi
# The one key it may use is org-data-kek (secrets.tf), by a role on the key alone and never on the vault. Any other key
# would let a compromised Hub use or change what the vault guards.
foreign_key=$(grep "azurerm_key_vault_key" <<< "$scopes" | grep -v 'azurerm_key_vault_key\.org_data_kek\.resource_versionless_id')
if [ -n "$foreign_key" ]; then
  echo "FAIL: the Hub identity has a role on a key that is not org-data-kek"; failed=1
fi
if ! grep -q 'azurerm_key_vault_key\.org_data_kek\.resource_versionless_id' <<< "$scopes"; then
  echo "FAIL: the Hub has no role on org-data-kek (test is broken or the Hub cannot unwrap its data keys)"; failed=1
fi
kek_block=$(grep -A3 'resource "azurerm_role_assignment" "hub_org_data_kek"' "$tf"/secrets.tf)
if ! grep -q 'scope.*org_data_kek.resource_versionless_id' <<< "$kek_block"; then
  echo "FAIL: hub_org_data_kek is not scoped to the key"; failed=1
fi
# The check must see the Hub's other roles, or it proves nothing.
if ! grep -q "azurerm_storage_container.recordings" <<< "$scopes"; then
  echo "FAIL: the scan did not find the Hub's recordings role (test is broken)"; failed=1
fi
[ "$failed" = 0 ] && echo "check-hub-roles: ok"
exit "$failed"
