#!/usr/bin/env bash
# Wraps an E-SBOM JSON document (esbom-v1) into a standard in-toto Statement v1
# envelope (https://in-toto.io/Statement/v1) with predicateType:
#   https://code-context-engine.github.io/attestations/esbom/v1
set -euo pipefail

esbom_path=""
output_path=""
subject_name="${INPUT_SUBJECT_NAME:-}"
subject_sha256="${INPUT_SUBJECT_SHA256:-}"
subject_path="${INPUT_SUBJECT_PATH:-}"
commit_sha="${GITHUB_SHA:-}"
repository="${GITHUB_REPOSITORY:-}"
lens_sha256=""

while (($#)); do
  case "$1" in
    --esbom)
      esbom_path="${2:-}"
      shift 2
      ;;
    --output|-o)
      output_path="${2:-}"
      shift 2
      ;;
    --subject-name)
      subject_name="${2:-}"
      shift 2
      ;;
    --subject-sha256)
      subject_sha256="${2:-}"
      shift 2
      ;;
    --subject-path)
      subject_path="${2:-}"
      shift 2
      ;;
    --commit)
      commit_sha="${2:-}"
      shift 2
      ;;
    --repository)
      repository="${2:-}"
      shift 2
      ;;
    --lens-sha256)
      lens_sha256="${2:-}"
      shift 2
      ;;
    *)
      echo "::error::unknown argument to wrap-intoto-statement.sh: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$esbom_path" || ! -s "$esbom_path" ]]; then
  echo "::error::wrap-intoto-statement.sh requires a non-empty --esbom file (got: ${esbom_path:-<empty>})" >&2
  exit 1
fi

if [[ -z "$output_path" ]]; then
  output_path="${esbom_path%.json}.intoto.json"
fi

compute_sha256() {
  local target="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$target" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$target" | awk '{print tolower($1)}'
  else
    python3 - "$target" <<'PY'
import hashlib, sys
with open(sys.argv[1], "rb") as f:
    print(hashlib.sha256(f.read()).hexdigest())
PY
  fi
}

# Validate or compute subject SHA-256 (fail closed on malformed digests or missing files).
if [[ -n "$subject_sha256" ]]; then
  subject_sha256="${subject_sha256#sha256:}"
  if [[ ! "$subject_sha256" =~ ^[A-Fa-f0-9]{64}$ ]]; then
    echo "::error::subject-sha256 must be a 64-character hex SHA-256 digest (got: $subject_sha256)" >&2
    exit 1
  fi
  subject_sha256="$(printf '%s' "$subject_sha256" | tr '[:upper:]' '[:lower:]')"
elif [[ -n "$subject_path" ]]; then
  resolved_subject_path="$subject_path"
  if [[ "$resolved_subject_path" != /* ]]; then
    resolved_subject_path="${GITHUB_WORKSPACE:-$PWD}/$resolved_subject_path"
  fi
  if [[ ! -f "$resolved_subject_path" ]]; then
    echo "::error::subject-path file does not exist: $resolved_subject_path" >&2
    exit 1
  fi
  subject_sha256="$(compute_sha256 "$resolved_subject_path")"
else
  subject_sha256="$(compute_sha256 "$esbom_path")"
fi

if [[ -z "$subject_name" ]]; then
  if [[ -n "$subject_path" ]]; then
    subject_name="$subject_path"
  elif [[ -n "$repository" ]]; then
    subject_name="pkg:github/${repository}"
  else
    subject_name="$(basename "${GITHUB_WORKSPACE:-$PWD}")"
  fi
fi

if [[ -z "$commit_sha" ]] && command -v git >/dev/null 2>&1; then
  commit_sha="$(git -C "${GITHUB_WORKSPACE:-$PWD}" rev-parse HEAD 2>/dev/null || true)"
fi

if command -v jq >/dev/null 2>&1; then
  jq -n \
    --slurpfile pred "$esbom_path" \
    --arg schema_uri "https://code-context-engine.github.io/schemas/intoto-esbom-v1.schema.json" \
    --arg pred_schema_uri "https://code-context-engine.github.io/schemas/esbom-v1.schema.json" \
    --arg subject_name "$subject_name" \
    --arg subject_sha256 "$subject_sha256" \
    --arg commit "$commit_sha" \
    --arg repo "$repository" \
    --arg lens_sha "$lens_sha256" \
    '{
      "$schema": $schema_uri,
      "_type": "https://in-toto.io/Statement/v1",
      "subject": [
        {
          "name": $subject_name,
          "digest": (
            { "sha256": $subject_sha256 }
            + (if ($commit | test("^[A-Fa-f0-9]{7,64}$")) then { "gitCommit": $commit } else {} end)
          )
        }
      ],
      "predicateType": "https://code-context-engine.github.io/attestations/esbom/v1",
      "predicate": (
        { "$schema": $pred_schema_uri }
        + $pred[0]
        + (if $commit != "" then { "commit": $commit } else {} end)
        + (if $repo != "" then { "repository": $repo } else {} end)
        + (if ($lens_sha | test("^[A-Fa-f0-9]{64}$")) then { "lens_file_sha256": $lens_sha } else {} end)
      )
    }' > "$output_path"
elif command -v python3 >/dev/null 2>&1; then
  python3 - "$esbom_path" "$output_path" "$subject_name" "$subject_sha256" "$commit_sha" "$repository" "$lens_sha256" <<'PY'
import json, re, sys

esbom_path, out_path, subj_name, subj_sha, commit, repo, lens_sha = sys.argv[1:8]
with open(esbom_path, encoding="utf-8") as f:
    pred = json.load(f)

predicate = {"$schema": "https://code-context-engine.github.io/schemas/esbom-v1.schema.json"}
predicate.update(pred)
if commit:
    predicate["commit"] = commit
if repo:
    predicate["repository"] = repo
if re.fullmatch(r"[A-Fa-f0-9]{64}", lens_sha or ""):
    predicate["lens_file_sha256"] = lens_sha

digest = {"sha256": subj_sha}
if re.fullmatch(r"[A-Fa-f0-9]{7,64}", commit or ""):
    digest["gitCommit"] = commit

stmt = {
    "$schema": "https://code-context-engine.github.io/schemas/intoto-esbom-v1.schema.json",
    "_type": "https://in-toto.io/Statement/v1",
    "subject": [{"name": subj_name, "digest": digest}],
    "predicateType": "https://code-context-engine.github.io/attestations/esbom/v1",
    "predicate": predicate,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(stmt, f, indent=2)
    f.write("\n")
PY
else
  echo "::error::jq or python3 is required to build the in-toto Statement v1 JSON" >&2
  exit 1
fi

echo "wrote in-toto E-SBOM statement $output_path (subject=$subject_name sha256=$subject_sha256)"
