# StackGen CCE Scan

[![GitHub Marketplace](https://img.shields.io/badge/Marketplace-StackGen%20CCE%20Scan-blue?logo=github)](https://github.com/marketplace/actions/stackgen-cce-scan)
[![Self-test](https://github.com/stackgenhq/cce-action/actions/workflows/self-test.yml/badge.svg)](https://github.com/stackgenhq/cce-action/actions/workflows/self-test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**[Developer guide](https://stackgenhq.github.io/cce-action/)** · **[Live demo & PR diff (#1)](https://github.com/Code-Context-Engine/esbom-reference-demo/pull/1)** · **[Code Context Engine portal](https://code-context-engine.github.io/)** · **[Workflow examples](examples/)** · **[CLI docs](https://appcd-dev.github.io/cce/)**

**`git diff` for Cloud API calls—catch new AWS, GCP, and Azure SDK usage on the pull request before `AccessDenied` hits staging.**

`StackGen CCE Scan` runs [Code Context Engine (`cce`)](https://appcd-dev.github.io/cce/) on your repository using deterministic [tree-sitter](https://tree-sitter.github.io/tree-sitter/) AST parsing across **Go, Python, Java, and JavaScript** to show which Cloud APIs your code actually calls, where every call lives (`file:line`), and what changed in a pull request.

---

## The 3 real problems this solves (without the compliance jargon)

### 1. Catch new Cloud API calls in PR review—before deploy fails with `AccessDenied`
Almost every cloud service already has `boto3`, `aws-sdk-go-v2`, `@azure/storage-blob`, or `google-cloud-storage` in its dependencies.
- When a developer or AI coding agent adds `secretsmanager.get_secret_value()` or `sts.assume_role()`, **`requirements.txt` and `go.mod` don't change** (Dependabot and package SBOMs see `0` diff) and **unit tests mock the SDK client and pass**.
- Without static call-site diffing, nobody notices the new permission requirement until deployment fails with `AccessDenied`—at which point someone under deadline pressure grants `secretsmanager:*` just to unblock the release.
- CCE posts a sticky comment on the PR (`Cloud API surface changed: +2 / −0` with exact `file:line` links) so you update the Terraform/IAM role *with* the code change. ([See a live example on PR #1](https://github.com/Code-Context-Engine/esbom-reference-demo/pull/1).)

### 2. Stop CloudTrail-only IAM right-sizing from breaking cold failover paths
Runtime IAM tools (CloudTrail / CIEM) only see what executed in the last 30–90 days. If your disaster-recovery failover or quarterly reconciliation function hasn't run this month, a CloudTrail-only tool tells you to delete its permissions—causing the next real failover to crash.
- Comparing your granted IAM role and CloudTrail logs against CCE's source-code inventory separates **genuinely dead permissions** (granted in IAM, zero call sites in code—safe to delete) from **cold failover paths** (cold at runtime, but still wired in `src/`—do not blindly prune).

### 3. Answer *"What cloud APIs does this repo touch?"* in 10 seconds with zero code exfiltration
Asking an LLM to read a 100k-line repository and guess its IAM permissions is slow, non-deterministic, and sends proprietary code over the wire. CCE parses the AST locally on your GitHub Actions runner in seconds with no StackGen account, no API keys, and no cloud credentials.

---

## Honest boundaries: what CCE does (and does not pretend to do)

Engineers distrust security tools that overpromise. Here is the exact contract:

| What CCE does well | What CCE does **not** pretend to do |
|---|---|
| **Deterministic `file:line` call-site receipts** for AWS, GCP, Azure, Kubernetes (`client-go`, `controller-runtime`, Python `kubernetes`, Java OpenAPI/Fabric8, JS `@kubernetes/client-node`), OCI, and custom lenses across Go, Python, Java, and JavaScript. | **Not a finished, deploy-ready IAM policy generator:** Resource ARNs (bucket names, KMS keys) usually come from runtime env vars or Terraform. CCE gives you the candidate *actions*; you still scope the *resources*. |
| **PR Cloud API diffs (`pr-review.yml`)** that flag added and removed SDK operations before merge, plus SARIF code-scanning alerts. | **Does not trace implicit downstream cloud calls:** If an S3 write triggers a server-side KMS key check on the wire, static AST parsing only sees the S3 SDK call in your code. Combine with deployment tests or runtime audit logs. |
| **Maps internal SDK wrappers via SHA-256-pinned lenses** (`--mapper-file` + `--mapper-sha256`) and verifies lens edits against regressions (**Gate 0**). | **Cannot see inside unmapped third-party facades** unless you scan the wrapper repo or add a YAML lens rule for your internal library. |
| **Strict fail-closed role drafts:** Never passes `--allow-inferred` for GCP IAM, Azure RBAC, or Kubernetes RBAC exports. If any operation isn't catalog-verified, role export aborts instead of guessing a permission. | **An empty report is not a security proof:** Dynamic reflection or shelling out to external CLI binaries won't appear in an AST scan. |

---

## What's included in `stackgenhq/cce-action@v1`

| Workflow / Action | When to use it | What it produces |
|---|---|---|
| **Pull-Request Cloud API Diff** (`stackgenhq/cce-action/.github/workflows/pr-review.yml@v1`) | On every `pull_request` | Base-vs-head Cloud API diff, sticky PR comment (`+Added / −Removed`), SARIF upload, and optional `fail-new: true` gate |
| **Repository Scan & Policy Drafts** (`stackgenhq/cce-action@v1` or `scan.yml@v1`) | On `push` or inside an existing CI job | Self-contained call-site report (`scan.json`), starter `aws-iam.json` / strict `gcp-iam.yaml` / strict `azure-rbac.json` / strict `k8s-rbac.yaml` drafts, `esbom.json` (with per-row `mapping_source`, `commit`, `lens_file_sha256`), `esbom.intoto.json`, and OpenSSF Gemara Layer 4 evaluation log (`gemara-log.json`) |
| **IAM Access Request Receipt** (`stackgenhq/cce-action/access-request@v1`) | When opening a platform/IAM review ticket | Commit-pinned `cce-access-request/v1` JSON with deduplicated operations, call-site counts, and `lens_sha256` |
| **First-Run Quickstart Bundle** (`stackgenhq/cce-action/quickstart@v1`) | Evaluating CCE on an unfamiliar repo | Self-contained HTML report, Cloud API BOM, SARIF, lens lockfile, and suggested GitHub workflow |
| **Lens Gate 0 Verification** (`stackgenhq/cce-action/lens-verify@v1`) | On PRs to your organization's custom lens YAML | Fixture diff verdict (`verdict=ok` or `regression`, `newly-mapped-count`, `regressed-count`) that fails on regressions |

---

## Quick start

### 1. Catch new Cloud API calls on every Pull Request (most popular)

```yaml
name: Cloud API PR Review
on: [pull_request]
permissions:
  contents: read
  packages: read
  pull-requests: write
  security-events: write

jobs:
  cloud-api-diff:
    uses: stackgenhq/cce-action/.github/workflows/pr-review.yml@v1
    with:
      language: AUTO
      fail-new: false # set true to block PRs that add unreviewed cloud operations
```

### 2. Scan a repository inside an existing job

```yaml
- uses: actions/checkout@v4
- uses: stackgenhq/cce-action@v1
  id: cce
  with:
    language: AUTO
    filter: cloud
```

### 3. Map internal SDK wrappers or tech debt with a custom lens

```yaml
- uses: actions/checkout@v4
- uses: stackgenhq/cce-action@v1
  with:
    language: AUTO
    lens: .cce/platform-wrappers.yaml
    filter: all
    lens-required: true
```

### 4. Generate an IAM review receipt or first-run HTML bundle

```yaml
# Commit-pinned operation receipt to attach to an IAM / Terraform PR
- uses: stackgenhq/cce-action/access-request@v1
  with:
    service: payments-api

# One-shot HTML report + Cloud API BOM + SARIF evaluation bundle
- uses: stackgenhq/cce-action/quickstart@v1
  with:
    path: .
```

See copy-pasteable workflows in [`examples/`](examples/), the **[live reference repository (`Code-Context-Engine/esbom-reference-demo`)](https://github.com/Code-Context-Engine/esbom-reference-demo)**, and the **[Developer guide](https://stackgenhq.github.io/cce-action/)**.

---

## Inputs

| Input | Default | Description |
|-------|---------|-------------|
| `path` | `.` | Directory to scan |
| `language` | `AUTO` | `GO`, `PYTHON`, `JAVA`, `JAVASCRIPT`, or `AUTO` |
| `filter` | `cloud` | `cloud` (built-in cloud providers) or `all` (include custom lens providers) |
| `format` | `json` | Primary report format |
| `output-dir` | `cce-results` | Directory where reports and policy drafts are written |
| `export-policies` | `true` | Export `aws-iam`, `gcp-iam`, `azure-rbac`, `k8s-rbac`, `esbom`, `gemara-log`, and `esbom.intoto.json` |
| `intoto-statement` | `true` | Emit an in-toto Statement v1 envelope (`esbom.intoto.json`) with predicateType `https://code-context-engine.github.io/attestations/esbom/v1` |
| `attest` | `false` | Sign and publish the in-toto E-SBOM attestation via GitHub Artifact Attestations / Sigstore (`actions/attest@v2`; requires `attestations: write` and `id-token: write`) |
| `subject-name` | empty | Optional in-toto subject name (e.g., `ghcr.io/org/service`). Defaults to `pkg:github/<owner>/<repo>` or `subject-path` |
| `subject-sha256` | empty | Optional 64-character hex SHA-256 digest of the subject artifact or container image |
| `subject-path` | empty | Optional file or binary path whose SHA-256 digest should be bound as the in-toto subject |
| `fail-on-empty` | `false` | Fail when total entitlements found is `0` |
| `lens` | empty | Workspace-relative custom lens YAML or pinned HTTPS URL |
| `lens-sha256` | empty | Expected SHA-256 digest (required for HTTPS lenses; automatic for local files) |
| `lens-required` | `false` | Fail unless the custom lens adds unique operations over the built-in baseline |
| `scan-timeout` | `0` | Wall-clock timeout in seconds for large repositories (`0` = no limit) |
| `diagnostics` | `false` | Opt in to sharing unresolved method signatures with StackGen to improve the built-in catalog. When `false`, the action also sets `DO_NOT_TRACK=1` so the CLI sends nothing |
| `log-level` | `info` | `debug`, `info`, `warn`, or `error` |
| `image` | `ghcr.io/stackgenhq/cce:0.0.59` | Tested CCE release version (installed via SHA-256-pinned & SLSA-attested release tarball by default, or custom container image override) |

## Outputs

| Output | Description |
|--------|-------------|
| `report-path` | Path to the primary scan report |
| `entitlement-count` | Total entitlements found in the report |
| `aws-iam-path` | Path to the AWS IAM policy JSON (or empty) |
| `gcp-iam-path` | Path to the strict GCP custom role YAML (empty if any permission is unverified) |
| `azure-rbac-path` | Path to the strict Azure RBAC role JSON (empty if any action is unverified) |
| `k8s-rbac-path` | Path to the strict Kubernetes `rbac.authorization.k8s.io/v1` `Role` YAML (empty if any operation is unverified) |
| `esbom-path` | Path to the self-contained cloud-neutral E-SBOM JSON (`$schema: https://code-context-engine.github.io/schemas/esbom-v1.schema.json`) |
| `gemara-log-path` | Path to the OpenSSF Gemara Layer 4 evaluation log JSON (`CNSC-ESBOM-01.1`..`05.1` via `github.com/gemaraproj/go-gemara`) |
| `intoto-statement-path` | Path to the in-toto Statement v1 E-SBOM JSON (`$schema: https://code-context-engine.github.io/schemas/intoto-esbom-v1.schema.json`) |
| `attestation-id` | GitHub Artifact Attestation ID when `attest: true` |
| `attestation-url` | GitHub Artifact Attestation verification URL when `attest: true` |
| `lens-file-sha256` | Verified SHA-256 digest of the active lens |
| `lens-new-operation-count` | Unique operations added by the lens when `lens-required: true` |
| `gaps-path` | Local `cce-gaps.json` listing unmapped cloud-shaped calls (empty when there are none or the CLI predates the feature). Stays in your workflow artifacts |
| `gap-count` | Distinct unmapped call signatures in `gaps-path` |
| `version` | Installed `cce` CLI version |
| `image` | Container image used to install `cce` (or `preinstalled`) |

## Requirements & Versioning

- **Runner**: Linux runner with Docker (`ubuntu-latest`) and `packages: read` permission to pull [`ghcr.io/stackgenhq/cce`](https://github.com/stackgenhq/homebrew-stackgen/pkgs/container/cce).
- **Versioning**: Use `@v1` to track compatible updates on the v1 line, or pin an exact release tag (`@v0.3.1`).

