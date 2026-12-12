#!/usr/bin/env bash
# Runs in the contest-mode job every few minutes: asks the Hub whether a contest is near and sets the Hub's size to
# match. It only changes the size when it differs, because a new size restarts the Hub and every stick reloads its
# history. On any error it leaves the size as it is: it never scales down because something failed.
set -eu

body=$(mktemp)
# The token goes in on stdin, so it is not in the process list.
code=$(curl -sS -m 20 -o "$body" -w '%{http_code}' -H @- \
  "https://$HUB_FQDN/api/v1/contest-mode?lead=$LEAD_MINUTES&grace=$GRACE_MINUTES" <<< "Authorization: Bearer $CK_CONTEST_MODE_TOKEN") || {
  echo "the Hub did not answer: size kept"
  exit 1
}
if [ "$code" = 503 ]; then
  echo "a contest window is not known yet: size kept"
  exit 0
fi
if [ "$code" != 200 ]; then
  echo "the Hub answered $code: size kept"
  exit 1
fi
# The Hub writes compact JSON.
if grep -q '"up":true' "$body"; then
  want="$UP_CPU $UP_MEMORY $UP_MIN_REPLICAS"
elif grep -q '"up":false' "$body"; then
  want="$DOWN_CPU $DOWN_MEMORY $DOWN_MIN_REPLICAS"
else
  echo "the Hub's answer was not understood: size kept"
  exit 1
fi

az login --identity --username "$AZURE_CLIENT_ID" --output none
az extension add --name containerapp --only-show-errors
# A container app that has min replicas 0 may leave the field out.
have=$(az containerapp show --resource-group "$RESOURCE_GROUP" --name "$HUB_APP" --output tsv \
  --query "join(' ', [to_string(properties.template.containers[0].resources.cpu), properties.template.containers[0].resources.memory, to_string(properties.template.scale.minReplicas || \`0\`)])")

# Compared as numbers: Azure writes 1 and 1.0, 2Gi and 2.0Gi alike.
same=$(echo "$have $want" | awk '{ gsub(/Gi/, ""); print ($1+0==$4+0 && $2+0==$5+0 && $3+0==$6+0) ? "yes" : "no" }')
if [ "$same" = yes ]; then
  echo "size is already $have: nothing to do"
  exit 0
fi
echo "size $have -> $want"
read -r cpu memory min_replicas <<< "$want"
az containerapp update --resource-group "$RESOURCE_GROUP" --name "$HUB_APP" \
  --cpu "$cpu" --memory "$memory" --min-replicas "$min_replicas" --output none
