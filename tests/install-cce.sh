#!/usr/bin/env bash
# Deterministic unit test suite for scripts/install-cce.sh SHA-256 verification.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
installer="$repo_root/scripts/install-cce.sh"
checksums="$repo_root/scripts/cce-checksums.txt"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# 1. Verify all 4 platform entries exist in scripts/cce-checksums.txt with valid 64-hex SHA-256 digests.
for target in linux_amd64 linux_arm64 darwin_amd64 darwin_arm64; do
  art="cce_0.0.58_${target}.tar.gz"
  sha="$(awk -v a="$art" '$2 == a {print $1}' "$checksums")"
  if [[ ! "$sha" =~ ^[a-f0-9]{64}$ ]]; then
    echo "FAIL: missing or malformed SHA-256 for $art in $checksums" >&2
    exit 1
  fi
done
echo "PASS: all 4 OS/arch targets pinned in scripts/cce-checksums.txt"

# 2. Simulate a valid archive install and verify SHA-256 check passes before extraction.
os="$(uname -s | tr '[:upper:]' '[:lower:]')"
arch="$(uname -m)"
[[ "$arch" == "x86_64" ]] && arch="amd64"
[[ "$arch" == "aarch64" ]] && arch="arm64"
art="cce_0.0.58_${os}_${arch}.tar.gz"

mkdir -p "$tmp/pkg" "$tmp/mirror/v0.0.58" "$tmp/bin"
cat > "$tmp/pkg/cce" <<'SH'
#!/usr/bin/env bash
echo "0.0.58 (test)"
SH
chmod +x "$tmp/pkg/cce"
tar -czf "$tmp/mirror/v0.0.58/$art" -C "$tmp/pkg" cce

if command -v sha256sum >/dev/null 2>&1; then
  good_sha="$(sha256sum "$tmp/mirror/v0.0.58/$art" | awk '{print $1}')"
else
  good_sha="$(shasum -a 256 "$tmp/mirror/v0.0.58/$art" | awk '{print $1}')"
fi
printf '%s  %s\n' "$good_sha" "$art" > "$tmp/good-checksums.txt"

CCE_FORCE_INSTALL=true \
CCE_CHECKSUMS_FILE="$tmp/good-checksums.txt" \
CCE_RELEASE_BASE_URL="file://$tmp/mirror" \
CCE_INSTALL_DIR="$tmp/bin" \
GITHUB_OUTPUT="$tmp/out.txt" \
GITHUB_PATH="$tmp/path.txt" \
  bash "$installer"

test -x "$tmp/bin/cce"
grep -Fxq "version=0.0.58" "$tmp/out.txt"
grep -Fxq "binary-sha256=$good_sha" "$tmp/out.txt"
echo "PASS: valid SHA-256 archive verified and installed"

# 3. Simulate a MITM / tampered tarball and verify install-cce.sh fails closed before extraction.
printf '0000000000000000000000000000000000000000000000000000000000000000  %s\n' "$art" > "$tmp/bad-checksums.txt"
rm -rf "$tmp/bin-bad"
if CCE_FORCE_INSTALL=true \
   CCE_CHECKSUMS_FILE="$tmp/bad-checksums.txt" \
   CCE_RELEASE_BASE_URL="file://$tmp/mirror" \
   CCE_INSTALL_DIR="$tmp/bin-bad" \
   bash "$installer" 2>/dev/null; then
  echo "FAIL: expected tampered tarball to fail closed on SHA-256 mismatch" >&2
  exit 1
fi
if [[ -e "$tmp/bin-bad/cce" ]]; then
  echo "FAIL: tampered archive must never be extracted" >&2
  exit 1
fi
echo "PASS: MITM / tampered tarball fails closed before extraction"
