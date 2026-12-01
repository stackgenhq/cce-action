#!/usr/bin/env bash
# Installs cce onto PATH by downloading the official release tarball over HTTPS
# (TLS 1.2+) and verifying its SHA-256 digest against the in-repo pinned
# scripts/cce-checksums.txt manifest BEFORE extracting the archive.
#
# Supports linux_amd64, linux_arm64, darwin_amd64, and darwin_arm64 without
# requiring a Docker daemon, eliminating mutable container-tag MITM risks.
# Falls back to Docker only if a caller explicitly passes a custom container
# image not covered by the pinned release checksum manifest.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checksums_file="${CCE_CHECKSUMS_FILE:-${script_dir}/cce-checksums.txt}"
default_version="0.0.59"
image="${INPUT_IMAGE:-ghcr.io/stackgenhq/cce:${default_version}}"
release_base_url="${CCE_RELEASE_BASE_URL:-https://releases.stackgen.com/binaries/cce}"
install_dir="${CCE_INSTALL_DIR:-$HOME/.local/bin}"

if [[ "${CCE_FORCE_INSTALL:-false}" != "true" ]] && command -v cce >/dev/null 2>&1; then
  version="$(cce --version 2>/dev/null | head -1 || true)"
  echo "Using existing cce on PATH: ${version:-unknown}"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    {
      echo "version=${version%% *}"
      echo "image=preinstalled"
    } >> "$GITHUB_OUTPUT"
  fi
  exit 0
fi

compute_sha256() {
  local target="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$target" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$target" | awk '{print tolower($1)}'
  else
    echo "::error::sha256sum or shasum is required to verify CCE binary integrity" >&2
    exit 1
  fi
}

detect_os() {
  case "$(uname -s)" in
    Linux) echo "linux" ;;
    Darwin) echo "darwin" ;;
    *)
      echo "::error::stackgenhq/cce-action supports Linux and macOS runners (got $(uname -s))" >&2
      exit 1
      ;;
  esac
}

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *)
      echo "::error::unsupported CPU architecture: $(uname -m) (expected x86_64/amd64 or aarch64/arm64)" >&2
      exit 1
      ;;
  esac
}

os="$(detect_os)"
arch="$(detect_arch)"

# Derive target version when image is ghcr.io/stackgenhq/cce:<ver> or bare <ver>.
target_version=""
if [[ "$image" =~ ^ghcr\.io/stackgenhq/cce:v?([0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?)$ ]]; then
  target_version="${BASH_REMATCH[1]}"
elif [[ "$image" =~ ^v?([0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?)$ ]]; then
  target_version="${BASH_REMATCH[1]}"
fi

artifact_name=""
expected_sha256="${INPUT_BINARY_SHA256:-}"
if [[ -n "$target_version" ]]; then
  artifact_name="cce_${target_version}_${os}_${arch}.tar.gz"
  if [[ -z "$expected_sha256" && -f "$checksums_file" ]]; then
    expected_sha256="$(awk -v art="$artifact_name" '$2 == art {print tolower($1); exit}' "$checksums_file")"
  fi
fi

if [[ -n "$target_version" && -n "$expected_sha256" ]]; then
  download_url="${release_base_url}/v${target_version}/${artifact_name}"
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' EXIT
  archive_path="${tmp_dir}/${artifact_name}"

  echo "Downloading ${download_url}"
  if [[ "$download_url" =~ ^file:// ]]; then
    cp "${download_url#file://}" "$archive_path"
  else
    curl --proto '=https' --tlsv1.2 -sSfL --retry 3 -o "$archive_path" "$download_url"
  fi

  actual_sha256="$(compute_sha256 "$archive_path")"
  expected_sha256="$(printf '%s' "$expected_sha256" | tr '[:upper:]' '[:lower:]')"
  if [[ "$actual_sha256" != "$expected_sha256" ]]; then
    echo "::error::SHA-256 verification failed for ${artifact_name} (possible MITM or tampered artifact): expected ${expected_sha256}, got ${actual_sha256}" >&2
    exit 1
  fi
  echo "Verified SHA-256 (${actual_sha256}) for ${artifact_name}"

  # Verify SLSA / Sigstore GitHub Artifact Attestation when downloading from HTTPS.
  if [[ ! "$download_url" =~ ^file:// ]] && command -v gh >/dev/null 2>&1; then
    if [[ "${INPUT_VERIFY_ATTESTATION:-false}" == "true" ]]; then
      GH_TOKEN="${GH_TOKEN:-${GITHUB_TOKEN:-}}" gh attestation verify "$archive_path" --repo appcd-dev/cce
      echo "Verified SLSA build provenance attestation for ${artifact_name}"
    elif [[ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ]]; then
      if GH_TOKEN="${GH_TOKEN:-${GITHUB_TOKEN:-}}" gh attestation verify "$archive_path" --repo appcd-dev/cce >/dev/null 2>&1; then
        echo "Verified SLSA build provenance attestation for ${artifact_name}"
      fi
    fi
  fi

  mkdir -p "$install_dir"
  tar -xzf "$archive_path" -C "$tmp_dir" cce
  mv "$tmp_dir/cce" "$install_dir/cce"
  chmod +x "$install_dir/cce"
  if [[ -n "${GITHUB_PATH:-}" ]]; then
    echo "$install_dir" >> "$GITHUB_PATH"
  fi
  export PATH="$install_dir:$PATH"

  version_line="$("$install_dir/cce" --version)"
  echo "$version_line"
  version="${version_line%% *}"

  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    {
      echo "version=$version"
      echo "image=$download_url"
      echo "binary-sha256=$actual_sha256"
    } >> "$GITHUB_OUTPUT"
  fi
  exit 0
fi

# Fallback for custom/air-gapped container images not in scripts/cce-checksums.txt.
if [[ "$os" != "linux" ]]; then
  echo "::error::Custom container image installs (${image}) require a Linux runner; for macOS use a pinned release in scripts/cce-checksums.txt"
  exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "::error::docker is required to install cce from custom container image ${image}"
  exit 1
fi

echo "Pulling custom image ${image}"
docker pull "$image"

cid="$(docker create --entrypoint /usr/local/bin/cce "$image")"
trap 'docker rm -f "$cid" >/dev/null 2>&1 || true' EXIT

mkdir -p "$install_dir"
docker cp "$cid:/usr/local/bin/cce" "$install_dir/cce"
chmod +x "$install_dir/cce"
if [[ -n "${GITHUB_PATH:-}" ]]; then
  echo "$install_dir" >> "$GITHUB_PATH"
fi
export PATH="$install_dir:$PATH"

version_line="$("$install_dir/cce" --version)"
echo "$version_line"
version="${version_line%% *}"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "version=$version"
    echo "image=$image"
  } >> "$GITHUB_OUTPUT"
fi
