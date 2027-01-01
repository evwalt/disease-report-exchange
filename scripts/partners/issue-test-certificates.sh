#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 ]]; then echo 'Usage: issue-test-certificates.sh NEW_OUTPUT_DIRECTORY' >&2; exit 2; fi
umask 077
mkdir -- "$1"
cd -- "$1"
mkdir issued
touch index.txt
printf '1000\n' >serial
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 30 -subj '/CN=Synthetic Exchange Test CA' \
    -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -keyout ca.key -out ca.pem
cat >ca.cnf <<'CONF'
[ca]
default_ca = test_ca
[test_ca]
database = index.txt
serial = serial
new_certs_dir = issued
certificate = ca.pem
private_key = ca.key
default_md = sha256
default_days = 7
policy = subject
x509_extensions = leaf
unique_subject = no
[subject]
commonName = supplied
[leaf]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = clientAuth
CONF
issue() {
    local name=$1
    shift
    openssl req -new -newkey rsa:2048 -nodes -subj "/CN=Synthetic Exchange $name" -keyout "$name.key" -out "$name.csr"
    openssl ca -batch -notext -config ca.cnf -in "$name.csr" -out "$name.pem" "$@"
}
issue valid -days 1
issue expired -startdate 20000101000000Z -enddate 20000102000000Z
issue future -startdate 20900101000000Z -enddate 20900102000000Z
issue wrong-partner
issue renewed
issue revoked
issue unknown
