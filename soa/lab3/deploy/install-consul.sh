#!/usr/bin/env bash
set -euo pipefail

lab_home=$(cd "$(dirname "$0")/.." && pwd)
version="${CONSUL_VERSION:-2.1.0}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
case "$(uname -m)" in
    x86_64) arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) echo 'Неподдерживаемая архитектура для установки Consul' >&2; exit 1 ;;
esac
[[ "$(uname -s)" == Linux ]]
destination="$lab_home/runtime/consul"
mkdir -p "$destination"
archive="consul_${version}_linux_${arch}.zip"
checksums="consul_${version}_SHA256SUMS"
release="https://releases.hashicorp.com/consul/$version"
temporary=$(mktemp -d "$destination/.install.XXXXXXXX")
trap 'rm -f -- "$temporary/$archive" "$temporary/$checksums" "$temporary/consul"; rmdir -- "$temporary"' EXIT
(
    cd "$temporary"
    curl -fsSLo "$archive" "$release/$archive"
    curl -fsSLo "$checksums" "$release/$checksums"
    awk -v file="$archive" '$2 == file { print }' "$checksums" | sha256sum --check
    unzip -oq "$archive" consul
    chmod 755 consul
    mv -f consul "$destination/consul"
)
"$destination/consul" version
