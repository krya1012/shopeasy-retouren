#!/usr/bin/env bash
# Imports the two workflows of this folder into the local n8n container and publishes them.
#
# The JSON files hold the placeholder GEMINI_CREDENTIAL_ID instead of the id of your Gemini credential. This script
# reads the id of the credential of type "googlePalmApi" (only id and type, never the key) from the n8n database,
# writes it into a temporary copy of each file and imports the copy. The repository never holds the id or the key.
#
# Needs: Docker, the n8n container named "n8n" (see sprint5-rpa-ai/README.md), a Gemini credential created in the
# n8n UI (Credentials -> Google Gemini(PaLM) Api).
set -euo pipefail

CONTAINER="${N8N_CONTAINER:-n8n}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORKFLOWS=(shopeasy-return-extract shopeasy-return-assess)
IDS=(shopeasyExtract01 shopeasyAssess01)

CRED_ID="$(docker exec "$CONTAINER" node --no-warnings -e '
const { DatabaseSync } = require("node:sqlite");
const db = new DatabaseSync("/home/node/.n8n/database.sqlite", { readOnly: true });
const rows = db.prepare("select id from credentials_entity where type = ?").all("googlePalmApi");
if (rows.length) process.stdout.write(rows[0].id);
')"
if [ -z "$CRED_ID" ]; then
  echo "No Gemini credential (type googlePalmApi) found in the n8n container '$CONTAINER'." >&2
  echo "Create it in the n8n UI first: Credentials -> Google Gemini(PaLM) Api." >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for i in "${!WORKFLOWS[@]}"; do
  name="${WORKFLOWS[$i]}"
  sed "s/GEMINI_CREDENTIAL_ID/$CRED_ID/g" "$HERE/$name.json" > "$TMP/$name.json"
  docker cp "$TMP/$name.json" "$CONTAINER:/tmp/$name.json"
  docker exec "$CONTAINER" n8n import:workflow --input="/tmp/$name.json"
  docker exec "$CONTAINER" n8n publish:workflow --id="${IDS[$i]}"
  docker exec -u root "$CONTAINER" rm -f "/tmp/$name.json" || true
done

echo "Imported and published: ${WORKFLOWS[*]}"
echo "Production webhooks: http://localhost:5678/webhook/return-extract and /webhook/return-assess"
echo "n8n applies published workflows after a restart: docker restart $CONTAINER (the data volume stays)."
