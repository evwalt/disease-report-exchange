#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
tools=${EXCHANGE_PIPELINE_TOOLS:-"$root/.local/pipeline-tools"}
if [[ $(uname -s) != Darwin || $(uname -m) != x86_64 ]]; then
    echo 'This release toolchain targets macOS x64.' >&2
    exit 2
fi
mkdir -p "$tools"
tools=$(cd "$tools" && pwd)
downloads=$(mktemp -d "$tools/install.XXXXXX")
trap 'rm -rf -- "$downloads"' EXIT
export PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1

verified_download() {
    local url=$1 file=$2 algorithm=$3 checksum=$4
    curl --fail --silent --show-error --location --retry 3 "$url" -o "$file"
    printf '%s  %s\n' "$checksum" "$file" | shasum -a "$algorithm" -c - >/dev/null
}

install_wheel() {
    local name=$1 version=$2 url=$3 digest=$4
    local target="$tools/$name-$version" wheel="$downloads/${url##*/}"
    if [[ ! -f $target/.installed ]]; then
        verified_download "$url" "$wheel" 256 "$digest"
        python3 -m venv "$target"
        "$target/bin/python" -m pip --isolated install --only-binary=:all: --index-url https://pypi.org/simple "$wheel" >&2
        touch "$target/.installed"
    fi
}

for tool in "$@"; do
    case $tool in
        dotnet)
            version=10.0.405
            target="$tools/dotnet-$version"
            if [[ ! -f $target/.installed ]]; then
                verified_download "https://builds.dotnet.microsoft.com/dotnet/Sdk/$version/dotnet-sdk-$version-osx-x64.tar.gz" \
                    "$downloads/dotnet.tar.gz" 512 \
                    7bfabbb3225bf94932bbc22e2bd736b4198c4411845de25e0f20c890acc018d3748932e243110a378d328e4fef46869e484d74078b180fbf596f5ded22db77e5
                mkdir -p "$target"
                tar -xzf "$downloads/dotnet.tar.gz" -C "$target"
                touch "$target/.installed"
            fi
            ;;
        bicep)
            version=0.50.24
            target="$tools/bicep-$version"
            if [[ ! -x $target/bin/bicep ]]; then
                verified_download "https://github.com/Azure/bicep/releases/download/v$version/bicep-osx-x64" \
                    "$downloads/bicep" 256 891f97bb29f1d02deae5f8da6b992e56b495cb3d2158fcd7f56b42715d8d5e1d
                mkdir -p "$target/bin"
                install -m 755 "$downloads/bicep" "$target/bin/bicep"
            fi
            target="$target/bin"
            ;;
        gitleaks)
            version=8.30.1
            target="$tools/gitleaks-$version"
            if [[ ! -x $target/bin/gitleaks ]]; then
                verified_download "https://github.com/gitleaks/gitleaks/releases/download/v$version/gitleaks_${version}_darwin_x64.tar.gz" \
                    "$downloads/gitleaks.tar.gz" 256 dfe101a4db2255fc85120ac7f3d25e4342c3c20cf749f2c20a18081af1952709
                mkdir -p "$target/bin"
                tar -xzf "$downloads/gitleaks.tar.gz" -C "$target/bin" gitleaks
            fi
            target="$target/bin"
            ;;
        semgrep)
            version=1.182.1
            install_wheel semgrep "$version" \
                "https://files.pythonhosted.org/packages/37/7e/20dafdcb0a7d11d6a5017601a3737ea3b4bea5628711db7fddde3f5ff3de/semgrep-${version}-cp310.cp311.cp312.cp313.cp314.py310.py311.py312.py313.py314-none-macosx_10_14_x86_64.whl" \
                1db6d5becbb60d697a312fce6ec7e00cfde4eff1d221cce7ce85c49df55240eb
            target="$tools/semgrep-$version/bin"
            ;;
        az)
            version=2.94.0
            install_wheel az "$version" \
                "https://files.pythonhosted.org/packages/47/e2/515ecdba6c3f6d95599f705b320bc888435a41d328b480194b71377d2c17/azure_cli-${version}-py3-none-any.whl" \
                658ede471c896eb977dfc70c4269c3e0540abca0fbcab8540a1fb57f6204f774
            target="$tools/az-$version/bin"
            ;;
        *)
            printf 'Unknown pipeline tool %s\n' "$tool" >&2
            exit 2
            ;;
    esac
    if [[ ${TF_BUILD:-} == True ]]; then
        printf '##vso[task.prependpath]%s\n' "$target"
    else
        printf '%s\n' "$target"
    fi
done
