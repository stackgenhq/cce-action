#!/usr/bin/env bash
# Runs cce against INPUT_PATH and optionally exports provider policies and
# in-toto Statement v1 E-SBOM envelopes.
# Diagnostics stay off unless CCE_DIAGNOSTICS=true (set from the action input).
# Catalog gaps (cloud-shaped calls CCE could not map) are always written to a
# local file when the installed CLI supports it; that file is never uploaded
# anywhere except your own workflow artifacts.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
path="${INPUT_PATH:-.}"
language="${INPUT_LANGUAGE:-AUTO}"
filter="${INPUT_FILTER:-cloud}"
format="${INPUT_FORMAT:-json}"
output_dir="${INPUT_OUTPUT_DIR:-cce-results}"
export_policies="${INPUT_EXPORT_POLICIES:-true}"
intoto_statement="${INPUT_INTOTO_STATEMENT:-true}"
attest="${INPUT_ATTEST:-false}"
subject_name="${INPUT_SUBJECT_NAME:-}"
subject_sha256="${INPUT_SUBJECT_SHA256:-}"
subject_path="${INPUT_SUBJECT_PATH:-}"
fail_on_empty="${INPUT_FAIL_ON_EMPTY:-false}"
log_level="${INPUT_LOG_LEVEL:-info}"
scan_timeout="${INPUT_SCAN_TIMEOUT:-0}"
lens="${INPUT_LENS:-}"
lens_sha256="${INPUT_LENS_SHA256:-}"
lens_required="${INPUT_LENS_REQUIRED:-false}"

compute_sha256() {
  local target="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$target" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$target" | awk '{print $1}'
  else
    echo "::error::sha256sum or shasum is required to calculate SHA-256" >&2
    exit 1
  fi
}

if ! command -v cce >/dev/null 2>&1; then
  echo "::error::cce is not on PATH; install-cce.sh must run first"
  exit 1
fi

if [[ "$path" != /* ]]; then
  path="${GITHUB_WORKSPACE:-$PWD}/$path"
fi
if [[ ! -d "$path" ]]; then
  echo "::error::scan path does not exist: $path"
  exit 1
fi

mkdir -p "$output_dir"
report_path="${output_dir}/scan.${format}"

# Newer CLIs can write unmapped cloud-shaped calls to a local JSON file. Detect
# the flag so older pinned CLI versions keep working unchanged.
gaps_path=""
gaps_args=()
cce_help="$(cce --help 2>&1 || true)"
if grep -q -- '--gaps-output' <<<"$cce_help"; then
  gaps_path="${output_dir}/cce-gaps.json"
  gaps_args=(--gaps-output "$gaps_path")
fi

# One DEBUG line per unmapped call: SDK-heavy repos produced tens of MB of log
# lines in fuzz runs (141k lines / 47MB for one Java monorepo), which can stall
# CI log ingestion. The local gaps file carries the same signal without the flood.
if [[ "$log_level" == "debug" ]]; then
  if [[ -n "$gaps_path" ]]; then
    echo "::warning::log-level=debug streams one DEBUG line per unmapped SDK call; large or SDK-heavy repos can produce tens of MB of logs and may slow CI log ingestion. Unmapped calls are already summarized in $gaps_path; prefer log-level=info."
  else
    echo "::warning::log-level=debug streams one DEBUG line per unmapped SDK call; large or SDK-heavy repos can produce tens of MB of logs and may slow CI log ingestion. Prefer log-level=info."
  fi
fi

if [[ "$lens_required" == "true" && -z "$lens" ]]; then
  echo "::error::lens-required=true requires a lens"
  exit 1
fi
if [[ "$lens_required" == "true" && "$format" != "json" ]]; then
  echo "::error::lens-required=true requires format=json so unique operation growth can be measured"
  exit 1
fi

# A repository-local lens is already pinned by the checkout. Hash its exact
# bytes as provenance and pass that pin to CCE; a remote lens needs a caller-
# supplied expected hash because there is no repository commit protecting it.
lens_args=()
lens_file_sha256=""
if [[ -n "$lens" ]]; then
  if [[ "$lens" =~ ^[Hh][Tt][Tt][Pp][Ss]:// ]]; then
    if [[ -z "$lens_sha256" ]]; then
      echo "::error::lens-sha256 is required for an HTTPS lens so remote content cannot change unnoticed"
      exit 1
    fi
    lens_file_sha256="$lens_sha256"
  elif [[ "$lens" =~ ^[a-zA-Z][a-zA-Z0-9+.-]*:// ]]; then
    echo "::error::lens must be a workspace file or HTTPS URL: $lens"
    exit 1
  else
    if [[ "$lens" != /* ]]; then
      lens="${GITHUB_WORKSPACE:-$PWD}/$lens"
    fi
    if [[ ! -f "$lens" ]]; then
      echo "::error::lens file does not exist: $lens"
      exit 1
    fi
    actual_sha="$(compute_sha256 "$lens")"
    if [[ -n "$lens_sha256" && "$lens_sha256" != "$actual_sha" ]]; then
      echo "::error::lens-sha256 mismatch for $lens: expected $lens_sha256, got $actual_sha"
      exit 1
    fi
    lens_sha256="$actual_sha"
    lens_file_sha256="$actual_sha"
  fi
  if ! grep -q -- '--mapper-sha256' <<<"$cce_help"; then
    echo "::error::Pinned lenses require CCE >= 0.0.38; set image to ghcr.io/stackgenhq/cce:0.0.38 or newer."
    exit 1
  fi
  lens_args=(--mapper-file "$lens" --mapper-sha256 "$lens_sha256")
  if [[ "$filter" == "cloud" ]]; then
    echo "::notice::A lens with custom providers such as TECH_DEBT requires filter=all; filter=cloud keeps cloud providers only."
  fi
fi

echo "Scanning $path (language=$language filter=$filter diagnostics=${CCE_DIAGNOSTICS:-false} lens=${lens:-built-in})"

run_scan() {
  local args=(
    --folder "$path"
    --language "$language"
    --filter "$filter"
    --format "$format"
    --log-level "$log_level"
    --output "$report_path"
    "${lens_args[@]}"
    "${gaps_args[@]}"
  )
  if [[ "$scan_timeout" != "0" && "$scan_timeout" != "" ]] && command -v timeout >/dev/null 2>&1; then
    # Fail fast on huge repos instead of letting the job burn its whole runner
    # budget and get cancelled by a workflow-level timeout-minutes (observed:
    # a 143k-file Java monorepo scanned for 14 minutes and produced nothing).
    local rc=0
    timeout --signal=INT --kill-after=15s "${scan_timeout}s" cce "${args[@]}" || rc=$?
    if [[ "$rc" -eq 124 ]]; then
      echo "::error::cce scan exceeded scan-timeout=${scan_timeout}s for $path. The repo is likely too large for a single scan; scan subdirectories, raise scan-timeout, or check the repo size first."
      exit 124
    fi
    return "$rc"
  fi
  cce "${args[@]}"
}

run_scan

if [[ ! -f "$report_path" ]]; then
  echo "::error::scan produced no report at $report_path"
  exit 1
fi

# The CLI writes the gaps file only when there are gaps.
gap_count=""
if [[ -n "$gaps_path" ]]; then
  if [[ -f "$gaps_path" ]]; then
    if command -v jq >/dev/null 2>&1; then
      gap_count="$(jq -r '[.items[]?] | length' "$gaps_path" 2>/dev/null || echo "")"
    fi
  else
    gaps_path=""
    gap_count="0"
  fi
fi

entitlement_count=0
if [[ "$format" == "json" ]]; then
  if command -v jq >/dev/null 2>&1; then
    entitlement_count=$(jq -r '.summary.total_entitlements // 0' "$report_path")
  else
    # Container image may not ship jq; keep the count best-effort.
    entitlement_count=$(grep -Eo '"total_entitlements"[[:space:]]*:[[:space:]]*[0-9]+' "$report_path" | head -1 | grep -Eo '[0-9]+$' || echo 0)
  fi
fi

lens_new_operation_count=""
if [[ "$lens_required" == "true" ]]; then
  if ! command -v jq >/dev/null 2>&1; then
    echo "::error::lens-required=true requires jq on the runner"
    exit 1
  fi
  baseline_path="${output_dir}/baseline-without-lens.json"
  lens_diff_path="${output_dir}/lens-added.json"
  echo "Measuring lens value against the built-in catalog (diagnostics disabled for baseline)"
  CCE_DIAGNOSTICS=false cce \
    --folder "$path" --language "$language" --filter "$filter" --format json \
    --log-level "$log_level" --output "$baseline_path"
  cce diff "$baseline_path" "$report_path" --mode tuple --format json -o "$lens_diff_path"
  lens_new_operation_count="$(jq -r '.added | length' "$lens_diff_path")"
  if [[ "$lens_new_operation_count" == "0" ]]; then
    echo "::error::lens added no unique provider/resource/operation mappings (lens-required=true). See $lens_diff_path"
    exit 1
  fi
  echo "Lens added $lens_new_operation_count unique operation(s)"
fi

if [[ "$fail_on_empty" == "true" && "$entitlement_count" == "0" ]]; then
  echo "::error::scan found zero entitlements and fail-on-empty is true"
  exit 1
fi

aws_iam_path=""
gcp_iam_path=""
azure_rbac_path=""
k8s_rbac_path=""
esbom_path=""
gemara_log_path=""
intoto_statement_path=""
intoto_subject_name=""
intoto_subject_sha256=""

try_export() {
  local fmt="$1"
  local provider="$2"
  local out="$3"
  shift 3
  if [[ -n "$provider" ]]; then
    if cce policy export "$report_path" --format "$fmt" --provider "$provider" "$@" -o "$out"; then
      echo "wrote $out"
      return 0
    fi
  else
    if cce policy export "$report_path" --format "$fmt" "$@" -o "$out"; then
      echo "wrote $out"
      return 0
    fi
  fi
  rm -f "$out"
  echo "no ${fmt} policy derived"
  return 0
}

if [[ "$export_policies" == "true" && "$format" == "json" ]]; then
  out_aws="${output_dir}/aws-iam.json"
  out_gcp="${output_dir}/gcp-iam.yaml"
  out_azure="${output_dir}/azure-rbac.json"
  out_k8s="${output_dir}/k8s-rbac.yaml"
  out_esbom="${output_dir}/esbom.json"
  out_gemara="${output_dir}/gemara-log.json"
  out_intoto="${output_dir}/esbom.intoto.json"

  try_export aws-iam AWS "$out_aws"
  [[ -f "$out_aws" ]] && aws_iam_path="$out_aws"

  try_export gcp-iam GCP "$out_gcp"
  [[ -f "$out_gcp" ]] && gcp_iam_path="$out_gcp"

  try_export azure-rbac AZURE "$out_azure"
  [[ -f "$out_azure" ]] && azure_rbac_path="$out_azure"

  try_export k8s-rbac KUBERNETES "$out_k8s"
  [[ -f "$out_k8s" ]] && k8s_rbac_path="$out_k8s"

  try_export gemara-log "" "$out_gemara"
  [[ -f "$out_gemara" ]] && gemara_log_path="$out_gemara"

  try_export esbom "" "$out_esbom"
  if [[ -f "$out_esbom" ]]; then
    if command -v jq >/dev/null 2>&1; then
      tmp_esbom="${out_esbom}.tmp"
      jq '{"$schema": "https://code-context-engine.github.io/schemas/esbom-v1.schema.json"} + .' "$out_esbom" > "$tmp_esbom" && mv "$tmp_esbom" "$out_esbom"
    fi
    esbom_path="$out_esbom"

    if [[ "$intoto_statement" == "true" || "$attest" == "true" ]]; then
      wrap_args=(
        --esbom "$out_esbom"
        --output "$out_intoto"
      )
      [[ -n "$subject_name" ]] && wrap_args+=(--subject-name "$subject_name")
      [[ -n "$subject_sha256" ]] && wrap_args+=(--subject-sha256 "$subject_sha256")
      [[ -n "$subject_path" ]] && wrap_args+=(--subject-path "$subject_path")
      [[ -n "$lens_file_sha256" ]] && wrap_args+=(--lens-sha256 "$lens_file_sha256")
      "$script_dir/wrap-intoto-statement.sh" "${wrap_args[@]}"
      if [[ -f "$out_intoto" ]]; then
        intoto_statement_path="$out_intoto"
        if command -v jq >/dev/null 2>&1; then
          intoto_subject_name="$(jq -r '.subject[0].name // ""' "$out_intoto")"
          intoto_subject_sha256="$(jq -r '.subject[0].digest.sha256 // ""' "$out_intoto")"
        fi
      fi
    fi
  fi
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "report-path=$report_path"
    echo "aws-iam-path=$aws_iam_path"
    echo "gcp-iam-path=$gcp_iam_path"
    echo "azure-rbac-path=$azure_rbac_path"
    echo "k8s-rbac-path=$k8s_rbac_path"
    echo "esbom-path=$esbom_path"
    echo "gemara-log-path=$gemara_log_path"
    echo "intoto-statement-path=$intoto_statement_path"
    echo "intoto-subject-name=$intoto_subject_name"
    echo "intoto-subject-sha256=$intoto_subject_sha256"
    echo "entitlement-count=$entitlement_count"
    echo "lens-file-sha256=$lens_file_sha256"
    echo "lens-new-operation-count=$lens_new_operation_count"
    echo "gaps-path=$gaps_path"
    echo "gap-count=$gap_count"
  } >> "$GITHUB_OUTPUT"
fi

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### CCE scan"
    echo
    echo "- Entitlements: **$entitlement_count**"
    echo "- Report: \`$report_path\`"
    if [[ -n "$esbom_path" ]]; then
      echo "- E-SBOM (\`esbom-v1\`): \`$esbom_path\`"
    fi
    if [[ -n "$k8s_rbac_path" ]]; then
      echo "- Kubernetes RBAC (\`k8s-rbac\`): \`$k8s_rbac_path\`"
    fi
    if [[ -n "$gemara_log_path" ]]; then
      echo "- OpenSSF Gemara Layer 4 log (\`gemara-log\`): \`$gemara_log_path\`"
    fi
    if [[ -n "$intoto_statement_path" ]]; then
      echo "- in-toto Statement v1: \`$intoto_statement_path\` (\`$intoto_subject_name\` @ \`sha256:${intoto_subject_sha256:0:12}…\`)"
    fi
    if [[ -n "$lens" ]]; then
      echo "- Lens: \`$lens\`"
      echo "- Lens SHA-256: \`$lens_file_sha256\`"
    fi
    if [[ -n "$lens_new_operation_count" ]]; then
      echo "- Unique operations added by lens: **$lens_new_operation_count**"
    fi
    if [[ -n "$gaps_path" ]]; then
      echo "- Unmapped cloud calls (catalog gaps${gap_count:+: **$gap_count**}): \`$gaps_path\` (kept in this workflow's artifacts; not sent anywhere)"
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

echo "CCE scan complete: entitlements=$entitlement_count report=$report_path"
