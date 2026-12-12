#!/usr/bin/env bash
# Copy a Hub's data from an OLD environment to a NEW one (the Sweden -> Poland move). Needs bash, az, curl, jq.
#
# What moves: every Cosmos document, the downloads/recordings/status blobs and the hub-secret-key secret.
# What cannot move: the org-data-kek Key Vault key (key backups do not restore across geographies). The Hub keeps
# wrapped data keys in documents as {"kid": <versioned key URL in the old vault>, "value": <RSA-OAEP-256 blob>}
# (ck-hub key_vault.rs: organisation private key in org_data.rs, stick session envelope in stick_sessions.rs). This
# script finds EVERY object of exactly that shape whose kid is in the old key, unwraps it with the old key, wraps
# the same bytes with the new key and swaps kid+value. Blobs are encrypted with those data keys, so they copy as is.
#
# RUN ORDER A (production move, Cosmos free tier: a subscription allows ONE free-tier account, so the old Cosmos account
# must be deleted before Terraform creates the new one; the old Key Vault and storage stay alive for the copy)
#   1. Rehearse the export: --export-only into a scratch directory against the live old side (reads only, no downtime;
#      delete the scratch dump afterwards). The import cannot be rehearsed yet: the new vault does not exist.
#   2. Start of downtime: stop the old Hub (min and max replicas 0) so nothing writes any more.
#   3. Export: --export-only --old-cosmos A --dump DIR writes DIR/documents.jsonl and DIR/MANIFEST (count and sha256),
#      after reading the data twice and comparing the document ids. Make 2 copies of DIR (the dump holds personal data
#      and is the only copy of the documents once step 4 is done; keep it private and delete it at the end).
#   4. The owner confirms, then the old Cosmos account is deleted. Keep the old Key Vault (it unwraps the keys) and storage.
#   5. Apply the new environment's Terraform (new vault with org-data-kek, empty Cosmos container, empty storage).
#      Production runs min_replicas 1 and the domain from HUB_DOMAIN, so this apply STARTS the new Hub on an empty
#      database and moves DNS to its proxy. Right after the apply stop it (az containerapp update --min-replicas 0
#      --max-replicas 0) and check the Cosmos container is still empty (the import refuses otherwise).
#   6. Rehearse the import with --dry-run (checks the dump, the old key and the new key, writes nothing), then run it:
#      --import-from DIR with --old-vault, --new-cosmos, --new-vault and the storage accounts (no --old-cosmos).
#      Secrets made outside Terraform must be listed or they are lost: --secret hub-secret-key (Terraform made a new
#      random one: the old value must win) --secret forge-update-key --secret forge-update-pubkey (ck-forge makes them
#      only when missing; a new key would make installed copies refuse every update).
#      It checks DIR against MANIFEST, rewraps the keys, upserts, copies blobs and secrets and verifies. It refuses a
#      target container that already holds documents.
#   7. Read the verification lines at the end (document ids match, no old key left, sample unwraps agree, blob
#      counts and bytes agree, secret hashes agree). Any failure exits non-zero: fix it and re-run with
#      --allow-nonempty (every step is an upsert or an overwrite, so a re-run is safe while the new Hub is off).
#   8. Start the new Hub (min and max replicas back to 1 and the tfvars max), check /health and a login.
#   9. Keep the old Key Vault and storage (Hub stopped) for rollback until the new one has run a while.
# One-shot mode (--old-cosmos and --new-cosmos together, no dump) still works when both Cosmos accounts exist at once.
#
# Caller needs: Cosmos DB Built-in Data Contributor (old: reader is enough; new: contributor), Key Vault Crypto User
# on the old key (unwrap) and Crypto User on the new key (wrap) (Crypto Officer is more than enough), Key Vault
# Secrets User on the old vault and Secrets Officer on the new, Storage Blob Data Contributor on both accounts and
# Storage Blob Data Delegator on the old account (user-delegation SAS for the server-side copy).
# Secrets are never printed; plaintext data keys only live in shell variables and curl stdin.

set -euo pipefail

usage() {
  cat >&2 <<'EOF'
usage: migrate-hub-data.sh --export-only --old-cosmos A --dump DIR [--database ckhub] [--old-container hub]
                                [--old-subscription ID]
       migrate-hub-data.sh [--dry-run] [--allow-nonempty] [--skip-blobs] (--old-cosmos A | --import-from DIR)
         --new-cosmos B --old-vault V --new-vault W [--old-storage S --new-storage T] [--database ckhub]
         [--old-container hub] [--new-container hub] [--old-key org-data-kek] [--new-key org-data-kek]
         [--old-subscription ID] [--new-subscription ID] [--secret hub-secret-key]... [--sample 10]
EOF
  exit 2
}
die() { echo "error: $*" >&2; exit 1; }

EXPORT_ONLY=0 DUMP='' IMPORT_FROM='' DRY=0 NONEMPTY=0 BLOBS=1 DB=ckhub OC=hub NC=hub OKEY=org-data-kek NKEY=org-data-kek SAMPLE=10
OLD_COSMOS='' NEW_COSMOS='' OLD_VAULT='' NEW_VAULT='' OLD_ST='' NEW_ST='' OSUB='' NSUB=''
SECRETS=()
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY=1; shift; continue ;;
    --allow-nonempty) NONEMPTY=1; shift; continue ;;
    --skip-blobs) BLOBS=0; shift; continue ;;
    --export-only) EXPORT_ONLY=1; shift; continue ;;
  esac
  [ $# -ge 2 ] || usage
  case $1 in
    --old-cosmos) OLD_COSMOS=$2 ;; --new-cosmos) NEW_COSMOS=$2 ;;
    --old-vault) OLD_VAULT=$2 ;; --new-vault) NEW_VAULT=$2 ;;
    --old-storage) OLD_ST=$2 ;; --new-storage) NEW_ST=$2 ;;
    --database) DB=$2 ;; --old-container) OC=$2 ;; --new-container) NC=$2 ;;
    --old-key) OKEY=$2 ;; --new-key) NKEY=$2 ;; --sample) SAMPLE=$2 ;;
    --old-subscription) OSUB=$2 ;; --new-subscription) NSUB=$2 ;;
    --dump) DUMP=$2 ;; --import-from) IMPORT_FROM=$2 ;;
    --secret) SECRETS+=("$2") ;;
    *) usage ;;
  esac
  shift 2
done
[ ${#SECRETS[@]} -gt 0 ] || SECRETS=(hub-secret-key)
if [ "$EXPORT_ONLY" = 1 ]; then
  [ -n "$OLD_COSMOS" ] && [ -n "$DUMP" ] && [ -z "$IMPORT_FROM" ] && [ "$DRY" = 0 ] || usage
else
  [ -n "$NEW_COSMOS" ] && [ -n "$OLD_VAULT" ] && [ -n "$NEW_VAULT" ] && [ -z "$DUMP" ] || usage
  # Exactly one source of the documents: the live old account or a dump.
  { [ -n "$OLD_COSMOS" ] && [ -z "$IMPORT_FROM" ]; } || { [ -z "$OLD_COSMOS" ] && [ -n "$IMPORT_FROM" ]; } || usage
fi
if [ "$BLOBS" = 1 ] && [ "$EXPORT_ONLY" = 0 ]; then [ -n "$OLD_ST" ] && [ -n "$NEW_ST" ] || usage; fi
# Names go into URLs and az arguments: allow only what Azure names allow.
for n in "$OLD_COSMOS" "$NEW_COSMOS" "$OLD_VAULT" "$NEW_VAULT" "$OLD_ST" "$NEW_ST" "$DB" "$OC" "$NC" "$OKEY" "$NKEY" "${SECRETS[@]}"; do
  [[ $n =~ ^[A-Za-z0-9-]*$ ]] || die "unsafe name: $n"
done
[[ $SAMPLE =~ ^[0-9]+$ ]] || die "--sample must be a number"
for t in az curl jq; do command -v "$t" >/dev/null || die "$t is required"; done

umask 077
W=$(mktemp -d)
# Git Bash: a Windows curl needs a drive path for -H @file.
! command -v cygpath >/dev/null || W=$(cygpath -m "$W")
trap 'rm -rf "$W"' EXIT # the export holds personal data: never leave it behind

OLD_KEY_URL="https://$OLD_VAULT.vault.azure.net/keys/$OKEY"
NEW_KEY_URL="https://$NEW_VAULT.vault.azure.net/keys/$NKEY"
# kid shape the Hub writes: <key url>/<32 hex version>. Anything else (e.g. "local-emulator") cannot be rewrapped here.
IS_WRAP='type == "object" and (keys == ["kid","value"]) and (.kid|type=="string") and (.value|type=="string")'

asub_old() { if [ -n "$OSUB" ]; then az "$@" --subscription "$OSUB"; else az "$@"; fi; }
asub_new() { if [ -n "$NSUB" ]; then az "$@" --subscription "$NSUB"; else az "$@"; fi; }
token() { az account get-access-token --resource "$1" --query accessToken -o tsv | tr -d '\r'; }

# --- Cosmos data plane with the caller's Entra token. Header files keep the token out of the process list.
mkhdr() { # file resource [extra header...]
  local f=$1 res=$2; shift 2
  {
    echo "Authorization: type%3Daad%26ver%3D1.0%26sig%3D$(token "$res")"
    echo "x-ms-version: 2018-12-31"
    echo "x-ms-date: $(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S GMT' | tr '[:upper:]' '[:lower:]')"
    printf "%s\n" "$@"
  } >"$f"
}
req() { # hdrfile url outfile curl-args... ; prints the status code; retries throttling
  local h=$1 url=$2 out=$3 n=0 code; shift 3
  while :; do
    code=$(curl -sS -o "$out" -D "$out.h" -w '%{http_code}' -H @"$h" "$@" "$url") || code=000
    case $code in
      429|449|503|000) n=$((n + 1)); [ $n -le 8 ] || { echo "$code"; return; }; sleep $((n * 2)) ;;
      *) echo "$code"; return ;;
    esac
  done
}

export_docs() { # account container outfile query ; one JSON document per line, system properties removed
  local acct=$1 coll=$2 out=$3 q=$4 cont='' code pages=0
  local h="$W/h.$acct.q"
  : >"$out"
  while :; do
    mkhdr "$h" "https://$acct.documents.azure.com" "content-type: application/query+json" \
      "x-ms-documentdb-isquery: True" "x-ms-documentdb-query-enablecrosspartition: True" "x-ms-max-item-count: 1000"
    local extra=(); [ -z "$cont" ] || extra=(-H "x-ms-continuation: $cont")
    code=$(req "$h" "https://$acct.documents.azure.com/dbs/$DB/colls/$coll/docs" "$W/page.json" "${extra[@]}" \
      --data-binary "$(jq -nc --arg q "$q" '{query:$q,parameters:[]}')")
    [ "$code" = 200 ] || die "Cosmos query on $acct/$coll returned $code: $(head -c 300 "$W/page.json")"
    jq -c '.Documents[] | del(._rid,._self,._etag,._attachments,._ts)' "$W/page.json" >>"$out"
    cont=$(grep -i '^x-ms-continuation:' "$W/page.json.h" | head -1 | cut -d' ' -f2- | tr -d '\r\n' || true)
    pages=$((pages + 1))
    [ -n "$cont" ] || break
  done
  echo "  exported $(wc -l <"$out" | tr -d ' ') documents from $acct/$coll ($pages pages)"
}

# --- Key Vault data plane
vault_post() { # url ; JSON body on stdin, response on stdout
  curl -sS --fail-with-body -H @"$W/vh" -H 'content-type: application/json' --data-binary @- "$1?api-version=7.4"
}
vault_refresh() { printf 'Authorization: Bearer %s\n' "$(token https://vault.azure.net)" >"$W/vh"; }

unwrap_to_new() { # old_kid old_value -> {"kid","value"} wrapped with the new key version; plaintext stays in variables
  local r
  r=$(jq -nc --arg v "$2" '{alg:"RSA-OAEP-256",value:$v}' | vault_post "$1/unwrapkey") || return 1
  jq -c '{alg:"RSA-OAEP-256",value:.value}' <<<"$r" | vault_post "$NEW_VERSION_URL/wrapkey" | jq -c '{kid,value}'
}
same_key() { # old_kid old_value new_kid new_value -> 0 if both unwrap to the same bytes
  local a b
  a=$(jq -nc --arg v "$2" '{alg:"RSA-OAEP-256",value:$v}' | vault_post "$1/unwrapkey" | jq -r .value) || return 1
  b=$(jq -nc --arg v "$4" '{alg:"RSA-OAEP-256",value:$v}' | vault_post "$3/unwrapkey" | jq -r .value) || return 1
  [ -n "$a" ] && [ "$a" = "$b" ]
}

if [ "$EXPORT_ONLY" = 1 ]; then
  echo "== export from $OLD_COSMOS/$OC to $DUMP"
  [ ! -e "$DUMP/documents.jsonl" ] || die "$DUMP/documents.jsonl exists: refusing to overwrite a dump, pick another directory"
  mkdir -p "$DUMP"
  export_docs "$OLD_COSMOS" "$OC" "$W/old.jsonl" "SELECT * FROM c"
  # Second read of the ids only: a page lost on the way (or a write during the export) shows as a difference.
  export_docs "$OLD_COSMOS" "$OC" "$W/ids2.jsonl" "SELECT c.pk, c.id FROM c"
  N=$(wc -l <"$W/old.jsonl" | tr -d ' ')
  [ "$N" -gt 0 ] || die "the container holds no documents: nothing to dump"
  jq -es 'all(.[]; has("id") and has("pk"))' "$W/old.jsonl" >/dev/null || die "a document has no id or pk"
  jq -r '.pk + "|" + .id' "$W/old.jsonl" | sort >"$W/ids.a"
  jq -r '.pk + "|" + .id' "$W/ids2.jsonl" | sort >"$W/ids.b"
  [ -z "$(uniq -d "$W/ids.a")" ] || die "duplicate pk|id in the export"
  cmp -s "$W/ids.a" "$W/ids.b" || die "second read differs from the export: is the old Hub stopped? Nothing was written"
  cp "$W/old.jsonl" "$DUMP/documents.jsonl"
  echo "$N $(sha256sum "$W/old.jsonl" | cut -d' ' -f1)" >"$DUMP/MANIFEST"
  [ "$(sha256sum "$DUMP/documents.jsonl" | cut -d' ' -f1)" = "$(cut -d' ' -f2 "$DUMP/MANIFEST")" ] || die "dump copy differs"
  echo "EXPORTED: $N documents (ids verified by a second read) in $DUMP. Make 2 copies; the dump holds personal data."
  exit 0
fi

if [ -n "$IMPORT_FROM" ]; then
  echo "== 1/6 read the dump $IMPORT_FROM"
  [ -s "$IMPORT_FROM/documents.jsonl" ] && [ -s "$IMPORT_FROM/MANIFEST" ] || die "$IMPORT_FROM has no documents.jsonl and MANIFEST"
  cp "$IMPORT_FROM/documents.jsonl" "$W/old.jsonl"
  read -r want_n want_sha <"$IMPORT_FROM/MANIFEST"
  [ "$(wc -l <"$W/old.jsonl" | tr -d ' ')" = "$want_n" ] && [ "$(sha256sum "$W/old.jsonl" | cut -d' ' -f1)" = "$want_sha" ] \
    || die "the dump does not match its MANIFEST (count or sha256): it is damaged, use the other copy"
  echo "  $want_n documents, sha256 matches the MANIFEST"
else
  echo "== 1/6 export from $OLD_COSMOS/$OC"
  export_docs "$OLD_COSMOS" "$OC" "$W/old.jsonl" "SELECT * FROM c"
fi
OLD_N=$(wc -l <"$W/old.jsonl" | tr -d ' ')

echo "== 2/6 find wrapped keys"
jq -c ".. | select($IS_WRAP)" "$W/old.jsonl" | sort -u >"$W/wraps.jsonl"
FOREIGN=$(jq -c "select(.kid|startswith(\"$OLD_KEY_URL/\")|not)" "$W/wraps.jsonl" | wc -l | tr -d ' ')
[ "$FOREIGN" = 0 ] || die "$FOREIGN wrapped key(s) are not from $OLD_KEY_URL (e.g. local-emulator): not rewrapped, stop"
WRAPS=$(wc -l <"$W/wraps.jsonl" | tr -d ' ')
echo "  $WRAPS distinct wrapped keys, all from $OLD_KEY_URL"
vault_refresh
NEW_VERSION_URL=$(curl -sS --fail-with-body -H @"$W/vh" "$NEW_KEY_URL?api-version=7.4" | jq -r .key.kid)
[[ $NEW_VERSION_URL =~ ^$NEW_KEY_URL/[0-9a-f]{32}$ ]] || die "new key $NEW_KEY_URL has no usable version"

if [ "$DRY" = 1 ]; then
  if [ "$WRAPS" -gt 0 ]; then
    unwrap_to_new "$(head -1 "$W/wraps.jsonl" | jq -r .kid)" "$(head -1 "$W/wraps.jsonl" | jq -r .value)" >/dev/null \
      || die "sample rewrap failed"
    echo "  sample rewrap with the new key: ok"
  fi
  if [ "$BLOBS" = 1 ]; then
    for c in downloads recordings status; do
      n=$(asub_old storage blob list --account-name "$OLD_ST" -c "$c" --auth-mode login --query 'length(@)' -o tsv 2>/dev/null | tr -d '\r') || n=missing
      echo "  old blobs in $c: ${n:-missing}"
    done
  fi
  for s in "${SECRETS[@]}"; do
    asub_old keyvault secret show --vault-name "$OLD_VAULT" -n "$s" --query id -o none && echo "  old secret $s: readable"
  done
  echo "DRY RUN: $OLD_N documents, $WRAPS wrapped keys. Nothing was written."
  exit 0
fi

echo "== 3/6 rewrap and import into $NEW_COSMOS/$NC"
export_docs "$NEW_COSMOS" "$NC" "$W/pre.jsonl" "SELECT c.id FROM c"
# Guard: the new Hub may already have written (a first user, a session). An upsert would overwrite it.
if [ -s "$W/pre.jsonl" ] && [ "$NONEMPTY" = 0 ]; then die "target container is not empty; pass --allow-nonempty to overwrite"; fi
: >"$W/map.jsonl"
while IFS= read -r line; do
  k=$(jq -r .kid <<<"$line") v=$(jq -r .value <<<"$line")
  jq -nc --arg k "$k" --arg v "$v" --argjson n "$(unwrap_to_new "$k" "$v")" '{key:($k+"|"+$v),value:$n}' >>"$W/map.jsonl" \
    || die "rewrap of a wrapped key failed"
done <"$W/wraps.jsonl"
jq -s 'from_entries' "$W/map.jsonl" >"$W/map.json"
jq -c --slurpfile m "$W/map.json" "walk(if $IS_WRAP then (\$m[0][.kid+\"|\"+.value] // error(\"unmapped wrapped key\")) else . end)" \
  "$W/old.jsonl" >"$W/new.jsonl"
[ "$(wc -l <"$W/new.jsonl" | tr -d ' ')" = "$OLD_N" ] || die "rewrite changed the document count"

done_n=0
mkhdr "$W/h.new.w" "https://$NEW_COSMOS.documents.azure.com" "content-type: application/json" "x-ms-documentdb-is-upsert: True"
t0=$SECONDS
while IFS=$'\t' read -r pk doc; do
  if [ $((SECONDS - t0)) -gt 1800 ]; then
    t0=$SECONDS
    mkhdr "$W/h.new.w" "https://$NEW_COSMOS.documents.azure.com" "content-type: application/json" "x-ms-documentdb-is-upsert: True"
  fi
  code=$(req "$W/h.new.w" "https://$NEW_COSMOS.documents.azure.com/dbs/$DB/colls/$NC/docs" "$W/resp.json" \
    -H "x-ms-documentdb-partitionkey: $pk" --data-binary "$doc")
  case $code in 200|201) ;; *) die "import failed with $code: $(head -c 300 "$W/resp.json")" ;; esac
  done_n=$((done_n + 1))
  [ $((done_n % 500)) -ne 0 ] || echo "  imported $done_n/$OLD_N"
done < <(jq -r '([.pk] | tojson) + "\t" + tojson' "$W/new.jsonl")
echo "  imported $done_n/$OLD_N"

echo "== 4/6 verify Cosmos"
export_docs "$NEW_COSMOS" "$NC" "$W/after.jsonl" "SELECT * FROM c"
FAIL=0
jq -r '.pk + "|" + .id' "$W/old.jsonl" | sort >"$W/ids.old"
jq -r '.pk + "|" + .id' "$W/after.jsonl" | sort >"$W/ids.new"
if cmp -s "$W/ids.old" "$W/ids.new"; then echo "  OK: $OLD_N document ids (pk|id) match"
else echo "  FAIL: document ids differ (old $OLD_N, new $(wc -l <"$W/ids.new" | tr -d ' '))"; FAIL=1; fi
if grep -q "$OLD_VAULT.vault.azure.net" "$W/after.jsonl"; then echo "  FAIL: old key URL still in the new container"; FAIL=1
else echo "  OK: no reference to the old vault is left"; fi
# Non-wrapped content must be byte-identical: compare the old and new documents with wrapped keys blanked.
BLANK="walk(if $IS_WRAP then {} else . end)"
if cmp -s <(jq -c "$BLANK" "$W/new.jsonl" | sort) <(jq -c "$BLANK" "$W/after.jsonl" | sort); then echo "  OK: documents read back as written"
else echo "  FAIL: read-back differs"; FAIL=1; fi
vault_refresh
bad=0
while IFS= read -r line; do
  k=$(jq -r .kid <<<"$line") v=$(jq -r .value <<<"$line")
  nk=$(jq -r --arg key "$k|$v" '.[$key].kid' "$W/map.json") nv=$(jq -r --arg key "$k|$v" '.[$key].value' "$W/map.json")
  same_key "$k" "$v" "$nk" "$nv" || bad=$((bad + 1))
done < <(shuf -n "$SAMPLE" "$W/wraps.jsonl" 2>/dev/null || head -n "$SAMPLE" "$W/wraps.jsonl")
if [ "$bad" = 0 ]; then echo "  OK: sampled wrapped keys unwrap to the same bytes with the old and new key"
else echo "  FAIL: $bad sampled wrapped key(s) differ"; FAIL=1; fi

echo "== 5/6 blobs"
if [ "$BLOBS" = 1 ]; then
  expiry=$(date -u -d '+6 hours' '+%Y-%m-%dT%H:%MZ')
  for c in downloads recordings status; do
    # status exists only where the outage queue is on; skip a container that is missing on either side.
    ex_o=$(asub_old storage container exists --account-name "$OLD_ST" -n "$c" --auth-mode login --query exists -o tsv | tr -d '\r')
    ex_n=$(asub_new storage container exists --account-name "$NEW_ST" -n "$c" --auth-mode login --query exists -o tsv | tr -d '\r')
    if [ "$ex_o" != true ] || [ "$ex_n" != true ]; then echo "  skip $c (old exists: $ex_o, new exists: $ex_n)"; continue; fi
    sas=$(asub_old storage container generate-sas --account-name "$OLD_ST" -n "$c" --as-user --auth-mode login \
      --permissions rl --expiry "$expiry" -o tsv | tr -d '\r')
    asub_new storage blob copy start-batch --account-name "$NEW_ST" --destination-container "$c" \
      --source-account-name "$OLD_ST" --source-container "$c" --source-sas "$sas" --auth-mode login -o none
    while :; do
      p=$(asub_new storage blob list --account-name "$NEW_ST" -c "$c" --auth-mode login --include c \
        --query "[?properties.copy.status=='pending'] | length(@)" -o tsv | tr -d '\r')
      [ "$p" = 0 ] || { echo "  $c: $p copies pending"; sleep 10; continue; }
      break
    done
    q='[length(@), sum([].properties.contentLength)]'
    o=$(asub_old storage blob list --account-name "$OLD_ST" -c "$c" --auth-mode login --query "$q" -o tsv | tr '\r\t\n' '  ')
    n=$(asub_new storage blob list --account-name "$NEW_ST" -c "$c" --auth-mode login --query "$q" -o tsv | tr '\r\t\n' '  ')
    failed=$(asub_new storage blob list --account-name "$NEW_ST" -c "$c" --auth-mode login --include c \
      --query "[?properties.copy.status=='failed'] | length(@)" -o tsv | tr -d '\r')
    if [ "$o" = "$n" ] && [ "$failed" = 0 ]; then echo "  OK: $c blobs and bytes match ($o)"
    else echo "  FAIL: $c old [$o] new [$n] failed copies $failed"; FAIL=1; fi
  done
else echo "  skipped (--skip-blobs)"; fi

echo "== 6/6 secrets"
for s in "${SECRETS[@]}"; do
  # Value goes through a private temp file (az takes --file), never through argv or the log.
  asub_old keyvault secret show --vault-name "$OLD_VAULT" -n "$s" --query value -o tsv | tr -d '\r\n' >"$W/secret"
  [ -s "$W/secret" ] || die "secret $s is empty or unreadable in $OLD_VAULT"
  asub_new keyvault secret set --vault-name "$NEW_VAULT" -n "$s" --file "$W/secret" --encoding utf-8 -o none
  asub_new keyvault secret show --vault-name "$NEW_VAULT" -n "$s" --query value -o tsv | tr -d '\r\n' >"$W/secret.new"
  if cmp -s "$W/secret" "$W/secret.new"; then echo "  OK: secret $s copied (values match)"
  else echo "  FAIL: secret $s differs after copy"; FAIL=1; fi
  rm -f "$W/secret" "$W/secret.new"
done

[ "$FAIL" = 0 ] || die "verification failed, see FAIL lines above"
echo "DONE: $OLD_N documents, $WRAPS wrapped keys rewrapped. Start the new Hub when ready."
