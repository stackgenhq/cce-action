# StackGen CCE Scan

[![GitHub Marketplace](https://img.shields.io/badge/Marketplace-StackGen%20CCE%20Scan-blue?logo=github)](https://github.com/marketplace/actions/stackgen-cce-scan)
[![Self-test](https://github.com/stackgenhq/cce-action/actions/workflows/self-test.yml/badge.svg)](https://github.com/stackgenhq/cce-action/actions/workflows/self-test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**[Developer guide and examples](https://stackgenhq.github.io/cce-action/)** · [Live E-SBOM Demo](https://github.com/Code-Context-Engine/esbom-reference-demo) · [GitHub Marketplace](https://github.com/marketplace/actions/stackgen-cce-scan) · [Workflow examples](examples/) · [CCE documentation](https://appcd-dev.github.io/cce/)

**Turn source code into Cloud API evidence inside GitHub Actions.**

`StackGen CCE Scan` runs [StackGen CCE (Cloud Code Entitlements)](https://appcd-dev.github.io/cce/) on your repository to discover the AWS, Google Cloud, and Azure APIs your Go, Python, Java, and JavaScript code actually calls—linking every operation to its exact file and line number.

---

## Why teams use StackGen CCE Scan

Cloud usage is usually scattered across SDK calls, tickets, and over-broad IAM policies. When someone asks *"What cloud services does this repo use?"* or *"Why does this service need that IAM role?"*, the answer shouldn't require a manual code audit.

- **See what your code actually calls**: Generate an up-to-date Cloud API inventory and Entitlement SBOM (E-SBOM) directly from source code on every push.
- **Catch cloud permission changes in code review**: See added and removed Cloud API operations on every pull request before merge—not when a deployment fails or an audit flags an over-privileged role.
- **Ground least-privilege IAM & RBAC in evidence**: Give security and platform reviewers call-site evidence and baseline AWS IAM, GCP IAM, and Azure RBAC policy drafts tied to a specific commit.
- **Map internal SDK wrappers and tech debt**: Teach CCE your organization's platform libraries, custom cloud wrappers, or migration categories with declarative **lenses**—no application code changes required.
- **Adopt with zero friction or lock-in**: Runs locally on your GitHub Actions runner with no StackGen account and no cloud credentials. Telemetry/diagnostics are off by default, and reports stay in your workflow artifacts.

---

## What you get

| Capability | What it produces | Why it matters |
|------------|------------------|----------------|
| **Repository Scan** (`stackgenhq/cce-action@v1` or `scan.yml`) | Source-linked Cloud API report (JSON), cloud-neutral E-SBOM, and strict AWS IAM, GCP IAM, and Azure RBAC policy exports | Establish a continuous baseline of cloud dependencies and minimum required permissions per service |
| **Pull-Request Cloud API Review** (`pr-review.yml`) | Base-vs-head Cloud API diff, sticky PR summary comment, GitHub Code Scanning SARIF, and optional policy gates | Review newly introduced cloud APIs alongside the code change that introduced them |
| **IAM Access Request** (`stackgenhq/cce-action/access-request@v1`) | Versioned `cce-access-request/v1` artifact with deduplicated operations, call-site counts, and commit provenance | Replace guesswork in IAM ticket reviews with verifiable source evidence |
| **Quickstart Bundle** (`stackgenhq/cce-action/quickstart@v1`) | First-run Cloud API BOM, shareable HTML report, SARIF, lens lockfile, and tailored GitHub workflow | Evaluate CCE on any repository in a single run and share human-readable findings immediately |
| **Lens Verification (Gate 0)** (`stackgenhq/cce-action/lens-verify@v1`) | Deterministic before/after verdict showing newly mapped operations and any regressions | Evolve organization-wide custom lenses safely with automated CI regression checks |

---

## Built for high-trust reviews

- **No guessed permissions in strict roles**: GCP IAM and Azure RBAC role exports use strict catalog mapping—if an operation cannot be verified without inference, no partial or guessed role is emitted.
- **Tamper-evident custom lenses**: Local lenses are SHA-256 hashed automatically, and remote HTTPS lenses require an explicit SHA-256 pin before any rules are loaded.
- **Evidence, not blind automation**: Static analysis shows what source code references so engineers and reviewers can scope resources, validate runtime requirements, and approve policies with confidence.

---

## Quick start

### 1. Inventory Cloud APIs on every push

```yaml
name: CCE
on: [push, pull_request]
permissions:
  contents: read
  packages: read
jobs:
  scan:
    uses: stackgenhq/cce-action/.github/workflows/scan.yml@v1
    with:
      language: AUTO
```

Or run the composite action as a step inside an existing job:

```yaml
- uses: actions/checkout@v4
- uses: stackgenhq/cce-action@v1
  with:
    language: AUTO
    filter: cloud
```

### 2. Review Cloud API diffs on every pull request

```yaml
jobs:
  cloud-api-review:
    uses: stackgenhq/cce-action/.github/workflows/pr-review.yml@v1
    with:
      language: AUTO
      fail-new: false
```

### 3. Generate an IAM access request or first-run quickstart bundle

```yaml
# Evidence artifact for IAM / security review
- uses: stackgenhq/cce-action/access-request@v1
  with:
    service: payments-api

# Shareable HTML + BOM + SARIF evaluation bundle
- uses: stackgenhq/cce-action/quickstart@v1
  with:
    path: .
```

### 4. Apply a custom organization lens

```yaml
- uses: actions/checkout@v4
- uses: stackgenhq/cce-action@v1
  with:
    language: AUTO
    lens: .cce/platform-wrappers.yaml
    filter: all
    lens-required: true
```

Explore complete, copy-pasteable workflows in [`examples/`](examples/) and the **[Developer guide](https://stackgenhq.github.io/cce-action/)**.

---

## Inputs

| Input | Default | Description |
|-------|---------|-------------|
| `path` | `.` | Directory to scan |
| `language` | `AUTO` | `GO`, `PYTHON`, `JAVA`, `JAVASCRIPT`, or `AUTO` |
| `filter` | `cloud` | `cloud` (built-in cloud providers) or `all` (include custom lens providers) |
| `format` | `json` | Primary report format |
| `output-dir` | `cce-results` | Directory where reports and policy drafts are written |
| `export-policies` | `true` | Export `aws-iam`, `gcp-iam`, `azure-rbac`, and `esbom` |
| `fail-on-empty` | `false` | Fail when total entitlements found is `0` |
| `lens` | empty | Workspace-relative custom lens YAML or pinned HTTPS URL |
| `lens-sha256` | empty | Expected SHA-256 digest (required for HTTPS lenses; automatic for local files) |
| `lens-required` | `false` | Fail unless the custom lens adds unique operations over the built-in baseline |
| `scan-timeout` | `0` | Wall-clock timeout in seconds for large repositories (`0` = no limit) |
| `diagnostics` | `false` | Opt in to sending unresolved method signatures to StackGen (`false` by default) |
| `log-level` | `info` | `debug`, `info`, `warn`, or `error` |
| `image` | `ghcr.io/stackgenhq/cce:0.0.38` | Tested CCE container image used to install the CLI |

## Outputs

| Output | Description |
|--------|-------------|
| `report-path` | Path to the primary scan report |
| `entitlement-count` | Total entitlements found in the report |
| `aws-iam-path` | Path to the AWS IAM policy JSON (or empty) |
| `gcp-iam-path` | Path to the strict GCP custom role YAML (empty if any permission is unverified) |
| `azure-rbac-path` | Path to the strict Azure RBAC role JSON (empty if any action is unverified) |
| `esbom-path` | Path to the cloud-neutral E-SBOM JSON (or empty) |
| `lens-file-sha256` | Verified SHA-256 digest of the active lens |
| `lens-new-operation-count` | Unique operations added by the lens when `lens-required: true` |
| `version` | Installed `cce` CLI version |
| `image` | Container image used to install `cce` (or `preinstalled`) |

## Requirements & Versioning

- **Runner**: Linux runner with Docker (`ubuntu-latest`) and `packages: read` permission to pull [`ghcr.io/stackgenhq/cce`](https://github.com/stackgenhq/homebrew-stackgen/pkgs/container/cce).
- **Versioning**: Use `@v1` to track compatible updates on the v1 line, or pin an exact release tag (`@v0.3.1`).

