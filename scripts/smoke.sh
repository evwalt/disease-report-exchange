#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
base=${EXCHANGE_URL:-http://127.0.0.1:7071/api}
mkdir -p build/smoke
auth=()
if [[ -n ${EXCHANGE_APIM_KEY:-} ]]; then auth=(-H "Ocp-Apim-Subscription-Key: $EXCHANGE_APIM_KEY"); fi
if [[ -n ${EXCHANGE_FUNCTION_KEY:-} ]]; then auth+=(-H "x-functions-key: $EXCHANGE_FUNCTION_KEY"); fi
if [[ -n ${EXCHANGE_CERT_SHA256:-} ]]; then auth+=(-H "x-exchange-certificate-sha256: $EXCHANGE_CERT_SHA256"); fi
if [[ -n ${EXCHANGE_CLIENT_CERT:-} ]]; then
    : "${EXCHANGE_CLIENT_KEY:?Set the PEM client private key}"
    auth+=(--cert "$EXCHANGE_CLIENT_CERT" --key "$EXCHANGE_CLIENT_KEY")
fi
send() {
    local name=$1 expected=$2 ack=$3 input=$4 actual
    actual=$(curl --silent --show-error --max-time 30 -o "build/smoke/$name.ack" -w '%{http_code}' \
        "${auth[@]}" -H 'Content-Type: application/hl7-v2' --data-binary "@$input" "$base/reports")
    if [[ $actual != "$expected" ]]; then
        printf '%s expected HTTP %s but got %s\n' "$name" "$expected" "$actual" >&2
        return 1
    fi
    tr '\r' '\n' <"build/smoke/$name.ack" | grep "^MSA|$ack|" >/dev/null
    printf '%s HTTP %s %s\n' "$name" "$actual" "$ack"
}
id=${EXCHANGE_SMOKE_ID:-"SMOKE-$(date +%s)-$$"}
destination=build/smoke
sample=data/synthetic/report.hl7
sed "s/SAMPLE-001/$id-OK/g" "$sample" > "$destination/accept.hl7"
sed -e "s/SAMPLE-001/$id-BAD/g" -e 's/FAKE-PATIENT-001[^^|]*\^\^\^FAKE-LAB\^MR~FAKE-ALIAS-001\^\^\^FAKE-LAB\^PI//g' "$sample" > "$destination/invalid.hl7"
sed -e "s/SAMPLE-001/$id-TYPE/g" -e 's/ORU\^R01\^ORU_R01/ADT^A01^ADT_A01/' "$sample" > "$destination/wrong-type.hl7"
sed -e "s/SAMPLE-001/$id-MANUAL/g" -e 's/Alameda/UNMAPPED-TEST/' "$sample" > "$destination/unknown.hl7"
sed 's/Example-only result/Different synthetic result/' "$destination/accept.hl7" > "$destination/conflict.hl7"
send accept 200 AA "$destination/accept.hl7"
send duplicate 200 AA "$destination/accept.hl7"
cmp "$destination/accept.ack" "$destination/duplicate.ack"
send invalid 422 AE "$destination/invalid.hl7"
tr '\r' '\n' < "$destination/invalid.ack" | grep '^ERR|' >/dev/null
send wrong-type 400 AR "$destination/wrong-type.hl7"
send unknown 202 AA "$destination/unknown.hl7"
send conflict 409 AE "$destination/conflict.hl7"
send conflict-retry 409 AE "$destination/conflict.hl7"
cmp "$destination/conflict.ack" "$destination/conflict-retry.ack"
curl -fsS --max-time 30 "${auth[@]}" "$base/health/ready" >/dev/null
curl -fsS --max-time 30 "${auth[@]}" "$base/health/live" >/dev/null
printf 'Ready and live checks passed\n'
