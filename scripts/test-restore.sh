#!/usr/bin/env bash
# Proves on AWS that deleted data can be recovered. Adds a marked entry, deletes
# it, restores the table to the moment before that into a temporary table, and
# looks for the entry there. The live table is only used for the marked entry.
set -euo pipefail

ENVIRONMENT="${ENVIRONMENT:-dev}"
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
table="job-tracker-$ENVIRONMENT"
restored="$table-restore-test"
id="restore-test-$(date +%s)"
key="{\"id\": {\"S\": \"$id\"}}"

cleanup() {
  aws dynamodb delete-item --table-name "$table" --key "$key" || true
  if aws dynamodb describe-table --table-name "$restored" >/dev/null 2>&1; then
    aws dynamodb wait table-exists --table-name "$restored" || true
    aws dynamodb delete-table --table-name "$restored" >/dev/null && echo "Removed the temporary table."
  fi
}

if aws dynamodb describe-table --table-name "$restored" >/dev/null 2>&1; then
  echo "ERROR: $restored already exists. Check it, and delete it first." >&2
  exit 1
fi
trap cleanup EXIT

echo "[1/4] Adding an entry, then deleting it by mistake..."
aws dynamodb put-item --table-name "$table" --item "{
  \"id\": {\"S\": \"$id\"}, \"company\": {\"S\": \"Restore test\"}, \"role\": {\"S\": \"Tester\"},
  \"link\": {\"S\": \"\"}, \"status\": {\"S\": \"saved\"}, \"updated\": {\"S\": \"$(date -u +%FT%TZ)\"}}"
sleep 20
moment="$(date -u +%s)"
sleep 20
aws dynamodb delete-item --table-name "$table" --key "$key"

echo "[2/4] Waiting until AWS can restore to that moment, usually five minutes..."
until latest="$(aws dynamodb describe-continuous-backups --table-name "$table" \
  --query 'ContinuousBackupsDescription.PointInTimeRecoveryDescription.LatestRestorableDateTime' --output text)" &&
  [[ "$(date -d "$latest" +%s)" -ge "$moment" ]]; do
  sleep 15
done

echo "[3/4] Restoring to $(date -u -d "@$moment" +%T) UTC, before the mistake..."
start="$(date +%s)"
aws dynamodb restore-table-to-point-in-time --source-table-name "$table" --target-table-name "$restored" \
  --restore-date-time "$moment" >/dev/null
until [[ "$(aws dynamodb describe-table --table-name "$restored" --query 'Table.TableStatus' --output text)" == ACTIVE ]]; do
  sleep 10
done
echo "Restored after $(($(date +%s) - start)) seconds."

echo "[4/4] Looking for the entry..."
found() { aws dynamodb get-item --table-name "$1" --key "$key" --query 'Item.company.S' --output text; }
[[ "$(found "$table")" == None ]] || { echo "FAIL: the entry was never deleted, so this proves nothing." >&2; exit 1; }
[[ "$(found "$restored")" == "Restore test" ]] || { echo "FAIL: the entry is not in the restored table." >&2; exit 1; }
echo "PASS: the deleted entry was recovered."
