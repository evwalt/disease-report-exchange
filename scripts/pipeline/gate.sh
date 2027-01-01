#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"

case ${1:-} in
    sast)
        settings=$(mktemp -d)
        trap 'rm -rf -- "$settings"' EXIT
        export XDG_CONFIG_HOME="$settings"
        export SSL_CERT_FILE="${SSL_CERT_FILE:-/etc/ssl/cert.pem}"
        semgrep scan --config pipelines/semgrep.yml --metrics=off --disable-version-check \
            --error src tests
        ;;
    dependencies)
        config=$(mktemp)
        trap 'rm -f -- "$config"' EXIT
        # Use the public advisory feed even on agents with a customized user NuGet configuration.
        cat >"$config" <<'XML'
<configuration>
  <packageSources><clear /><add key="nuget.org" value="https://api.nuget.org/v3/index.json" /></packageSources>
  <auditSources><clear /><add key="nuget.org" value="https://api.nuget.org/v3/index.json" /></auditSources>
</configuration>
XML
        scripts/dotnet.sh restore --configfile "$config" --force-evaluate \
            -p:NuGetAudit=true -p:NuGetAuditMode=all -p:NuGetAuditLevel=low \
            -warnaserror:NU1900,NU1901,NU1902,NU1903,NU1904,NU1905
        ;;
    secrets)
        target=${2:-"$root"}
        exec gitleaks dir --verbose --no-banner --redact=100 --exit-code 17 "$target"
        ;;
    *)
        echo 'Usage: gate.sh sast|dependencies|secrets [SOURCE_SNAPSHOT]' >&2
        exit 2
        ;;
esac
