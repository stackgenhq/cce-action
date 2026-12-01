#!/usr/bin/env bash
# Deterministic unit test suite for scripts/wrap-intoto-statement.sh.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
wrapper="$repo_root/scripts/wrap-intoto-statement.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/esbom.json" <<'JSON'
{
  "schema_version": "esbom-v1",
  "files_scanned": 2,
  "entitlements": [
    {
      "provider": "AWS",
      "resource": "secretsmanager",
      "operation": "get_secret_value",
      "canonical_permission": "secretsmanager:GetSecretValue",
      "mapping_confidence": "exact",
      "evidence": [
        {
          "file": "src/payments_service.py",
          "line": 19,
          "method": "boto3.client('secretsmanager').get_secret_value"
        }
      ]
    }
  ]
}
JSON

# Case 1: Default subject (hashes esbom.json, uses GITHUB_REPOSITORY + GITHUB_SHA)
GITHUB_REPOSITORY="Code-Context-Engine/esbom-reference-demo" \
GITHUB_SHA="b8b64353a850fb313638d33d0eade1e6d89ad2e4" \
  bash "$wrapper" \
    --esbom "$tmp/esbom.json" \
    --output "$tmp/stmt-default.intoto.json" \
    --lens-sha256 "ffe3e900c475e3a6f2211052a30da6041e882dd01eb1ed01415e8893220bd984"

jq -e '._type == "https://in-toto.io/Statement/v1"' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.predicateType == "https://code-context-engine.github.io/attestations/esbom/v1"' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.subject[0].name == "pkg:github/Code-Context-Engine/esbom-reference-demo"' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.subject[0].digest.sha256 | test("^[a-f0-9]{64}$")' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.subject[0].digest.gitCommit == "b8b64353a850fb313638d33d0eade1e6d89ad2e4"' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.predicate["$schema"] == "https://code-context-engine.github.io/schemas/esbom-v1.schema.json"' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.predicate.schema_version == "esbom-v1"' "$tmp/stmt-default.intoto.json" >/dev/null
jq -e '.predicate.lens_file_sha256 == "ffe3e900c475e3a6f2211052a30da6041e882dd01eb1ed01415e8893220bd984"' "$tmp/stmt-default.intoto.json" >/dev/null
echo "PASS: default in-toto Statement v1 envelope"

# Case 2: Explicit --subject-name and --subject-sha256 (with sha256: prefix stripped)
bash "$wrapper" \
  --esbom "$tmp/esbom.json" \
  --output "$tmp/stmt-image.intoto.json" \
  --subject-name "ghcr.io/code-context-engine/payments-api" \
  --subject-sha256 "sha256:8F434346648F6B96DF89DDA901C5176B10A6D83961DD3C1AC88B59B2DC327AA4"

jq -e '.subject[0].name == "ghcr.io/code-context-engine/payments-api"' "$tmp/stmt-image.intoto.json" >/dev/null
jq -e '.subject[0].digest.sha256 == "8f434346648f6b96df89dda901c5176b10a6d83961dd3c1ac88b59b2dc327aa4"' "$tmp/stmt-image.intoto.json" >/dev/null
echo "PASS: explicit image subject-name and subject-sha256"

# Case 3: Explicit --subject-path computes exact file SHA-256
printf 'binary-artifact-bytes\n' > "$tmp/artifact.bin"
bash "$wrapper" \
  --esbom "$tmp/esbom.json" \
  --output "$tmp/stmt-file.intoto.json" \
  --subject-path "$tmp/artifact.bin"

jq -e '.subject[0].digest.sha256 | test("^[a-f0-9]{64}$")' "$tmp/stmt-file.intoto.json" >/dev/null
echo "PASS: subject-path SHA-256 calculation"

# Case 4: Malformed --subject-sha256 must fail closed
if bash "$wrapper" --esbom "$tmp/esbom.json" --output "$tmp/bad.json" --subject-sha256 "not-a-sha256" 2>/dev/null; then
  echo "FAIL: expected malformed subject-sha256 to fail closed" >&2
  exit 1
fi
echo "PASS: malformed subject-sha256 fails closed"

# Case 5: Non-existent --subject-path must fail closed
if bash "$wrapper" --esbom "$tmp/esbom.json" --output "$tmp/bad2.json" --subject-path "$tmp/does-not-exist.bin" 2>/dev/null; then
  echo "FAIL: expected missing subject-path to fail closed" >&2
  exit 1
fi
echo "PASS: missing subject-path fails closed"
