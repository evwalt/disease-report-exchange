#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
base=${EXCHANGE_URL:-http://127.0.0.1:7071/api}
certificates=${1:?Pass certificate directory}
fixture=data/synthetic/report.hl7
thumbprint() { openssl x509 -in "$1" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d ':'; }
check() {
    local name=$1 expected=$2 reason=$3 facility=${4:-SYNTHETIC-FACILITY} status
    local headers=()
    if [[ $name != missing ]]; then
        headers=(-H "x-exchange-certificate-sha256: $(thumbprint "$certificates/$name.pem")")
    fi
    sed -e "s/SAMPLE-001/CI-CERT-$name/" -e "s/|SYNTHETIC-FACILITY|/|$facility|/" "$fixture" >"$certificates/request.hl7"
    status=$(curl -sS --max-time 30 -o "$certificates/response" -w '%{http_code}' \
        "${headers[@]}" -H 'Content-Type: application/hl7-v2' --data-binary "@$certificates/request.hl7" "$base/reports")
    [[ $status == "$expected" ]] || { printf '%s expected %s, got %s\n' "$name" "$expected" "$status" >&2; return 1; }
    if [[ $expected == 200 ]]; then
        tr '\r' '\n' <"$certificates/response" | grep -q "^MSA|AA|CI-CERT-$name"
    else
        python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["reason"] == sys.argv[2]' "$certificates/response" "$reason"
    fi
    printf '%s HTTP %s %s\n' "$name" "$status" "$reason"
}

check valid 200 Accepted
check missing 403 MissingCertificate
check expired 403 ExpiredCertificate
check future 403 CertificateNotYetValid
check unknown 403 UnknownCertificate
check wrong-partner 403 WrongSender
check revoked 403 RevokedCertificate
check renewed 200 Accepted
check valid 200 Accepted
