# CCE Action developer guide

> `git diff` for Cloud API calls: catch new AWS, GCP, and Azure SDK usage on pull requests before `AccessDenied` hits staging, and protect cold failover code paths from blind CloudTrail-only IAM pruning.

CCE Action runs [StackGen CCE](https://appcd-dev.github.io/cce/) against the repository where a GitHub workflow is running across Go, Python, Java, and JavaScript. No CCE account or cloud credentials are required, field diagnostics are off by default, and reports remain available as workflow artifacts.

- ** Why not just use Dependabot or package SBOMs?** Most services already import `boto3` or `aws-sdk-go-v2`. Adding `secretsmanager.get_secret_value()` or `sts.assume_role()` changes zero lines in `requirements.txt` or `go.mod`, so package scanners see nothing while your required IAM scope expands.
- **Why not rely solely on 30-day CloudTrail / CIEM logs?** Runtime logs only show what executed recently. Pruning permissions based solely on CloudTrail deletes cold disaster-recovery and failover code paths. CCE shows which permissions are still wired to functions in your source tree.
- **Honest static boundaries:** Static AST parsing maps visible SDK calls (and internal wrappers via SHA-256-pinned lenses) to candidate operations and `file:line` receipts. It does not know runtime resource ARNs injected via environment variables or implicit downstream wire calls (such as KMS checks behind an encrypted S3 bucket)—your team still scopes resource ARNs and validates roles in deployment.

## Quick start

Create `.github/workflows/cce.yml`:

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
      filter: cloud
```

Open the workflow run and download the `cce-results` artifact. Use `@v0.3.1` instead of `@v1` when you want an exact action release.

## Use inside an existing job

```yaml
- uses: actions/checkout@v4
- uses: stackgenhq/cce-action@v1
  id: cce
  with:
    language: AUTO
    filter: cloud
- uses: actions/upload-artifact@v4
  with:
    name: cce-results
    path: cce-results/*
```

The reusable workflows perform checkout and artifact upload themselves. Composite actions require `actions/checkout` first.

## Worked example: scan a public repository

This workflow checks out [AWS Samples' Lambda Extensions repository](https://github.com/aws-samples/aws-lambda-extensions) at a fixed commit, scans its Python source, and uploads the JSON result. Add it to any repository and run it manually; no AWS credentials or CCE account are needed.

```yaml
name: CCE public repository example
on: workflow_dispatch
permissions:
  contents: read
  packages: read
jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          repository: aws-samples/aws-lambda-extensions
          ref: cfed93e212d6415115d6a0a8a10885cded5a2b3b
      - uses: stackgenhq/cce-action@v1
        with:
          language: PYTHON
          filter: cloud
          output-dir: cce-results
      - uses: actions/upload-artifact@v4
        with:
          name: cce-public-repo-results
          path: cce-results/*
```

[Copy this workflow](https://github.com/stackgenhq/cce-action/blob/main/examples/public-repo.yml). The reusable scan workflow is simpler when scanning the repository that owns the workflow; explicit checkout is needed for this public-repository demonstration.

### What the result looks like

CCE 0.0.38 examined 313 files and emitted 10 AWS evidence rows at the pinned commit. This excerpt keeps the summary and one complete Secrets Manager call:

```json
{
  "files_scanned": 313,
  "summary": {
    "total_entitlements": 10,
    "by_provider": { "AWS": 10 }
  },
  "example": {
    "provider": "AWS",
    "resource": "secretsmanager",
    "operation": "get_secret_value",
    "file": "python-example-telemetry-opensearch-extension/python-example-telemetry-opensearch-extension/telemetry_dispatcher.py",
    "line": 19,
    "column": 19,
    "method": "boto3.client('secretsmanager').get_secret_value",
    "signature": "sm_client.get_secret_value(SecretId=os.getenv('AUTH_SECRET'))",
    "import_path": "boto3.client('secretsmanager')"
  }
}
```

[Download the complete, unabridged 10-row JSON report](https://appcd-dev.github.io/cce/examples/assets/aws-lambda-extensions-python-0.0.38.json). It contains four API operation rows (two `get_secret_value` and two correctly mapped S3 `put_object` calls), four client-construction rows, and two S3 `Bucket` accessor rows. The full field guide also expands the complete JSON inline.

### What it means and why it matters

- `files_scanned` describes analysis scope, not the number of cloud calls.
- `total_entitlements` counts emitted evidence rows, not unique API operations or IAM permissions. Client construction can produce separate rows.
- `provider`, `resource`, and `operation` classify the call as AWS Secrets Manager `get_secret_value`.
- `file`, `line`, and `column` link the finding to [the exact source line](https://github.com/aws-samples/aws-lambda-extensions/blob/cfed93e212d6415115d6a0a8a10885cded5a2b3b/python-example-telemetry-opensearch-extension/python-example-telemetry-opensearch-extension/telemetry_dispatcher.py#L19). `method`, `signature`, and `import_path` explain the SDK match.
- A reviewer can use this evidence when evaluating `secretsmanager:GetSecretValue`, then choose the secret ARN and validate the execution role. CCE does not make that grant automatically.

The scan does not execute code, read secret values, prove runtime coverage, or test effective IAM. Treat it as review evidence, not a ready-to-deploy policy. See the [full CLI reproduction and field guide](https://appcd-dev.github.io/cce/examples/cloud-api-inventory/) for the local command, complete explanation, and access-request next step.

## Workflows

### Scan

Produces a JSON Cloud API report (with per-row `mapping_source`, `commit`, and `lens_file_sha256`) and, by default, attempts AWS IAM (`aws-iam.json`), GCP IAM (`gcp-iam.yaml`), Azure RBAC (`azure-rbac.json`), Kubernetes RBAC (`k8s-rbac.yaml`), cloud-neutral E-SBOM (`esbom.json` + `esbom.intoto.json`), and OpenSSF Gemara Layer 4 evaluation log (`gemara-log.json`) exports. Strict GCP, Azure, and Kubernetes RBAC exports do not publish unverified inferred permissions; check the relevant output path before consuming a role.

With `cce >= 0.0.58` installed by the action, you can also run Three-Plane Entitlement Reconciliation directly in your workflow without Python scripts:

```yaml
- name: Reconcile Static E-SBOM against Granted IAM & Runtime Audit Logs
  run: |
    cce reconcile \
      --esbom "${{ steps.cce.outputs.esbom-path }}" \
      --granted iac/granted-iam-policy.json \
      --runtime telemetry/cloudtrail-window.json \
      -o cce-results/three-plane-verdict.json
```

Example: <https://github.com/stackgenhq/cce-action/blob/main/examples/scan.yml>

### Pull-request review

Scans the base and head revisions, posts one sticky Cloud API diff, and publishes JSON, Markdown, and optional SARIF evidence.

```yaml
name: CCE Cloud API review
on: [pull_request]
permissions:
  contents: read
  packages: read
  pull-requests: write
  security-events: write
jobs:
  review:
    uses: stackgenhq/cce-action/.github/workflows/pr-review.yml@v1
    with:
      language: AUTO
      filter: cloud
      fail-new: false
```

Set `comment: false` or `upload-sarif: false` to disable either publication. Fork PRs skip comment and SARIF writes when the normal token cannot publish safely; artifacts and summaries remain available.

Example: <https://github.com/stackgenhq/cce-action/blob/main/examples/pr-review.yml>

### IAM access request

Creates a versioned `cce-access-request/v1` JSON artifact containing deduplicated provider/resource/operation evidence, call-site counts, service, commit, and mapping provenance.

```yaml
jobs:
  request:
    uses: stackgenhq/cce-action/.github/workflows/access-request.yml@v1
    with:
      path: .
      service: payments-api
```

The default flow needs no cross-repository token. Download the artifact and attach it to your IAM review process.

Example: <https://github.com/stackgenhq/cce-action/blob/main/examples/access-request.yml>

### Quickstart bundle

Creates a Cloud API BOM, self-contained HTML report, SARIF, lens lockfile, and suggested CI workflow:

```yaml
jobs:
  quickstart:
    uses: stackgenhq/cce-action/.github/workflows/quickstart.yml@v1
    with:
      path: .
```

Example: <https://github.com/stackgenhq/cce-action/blob/main/examples/quickstart.yml>

### Lens Gate 0

Compares current and candidate lenses against committed fixtures. It reports newly mapped and regressed rows and uploads verdict JSON even when a regression fails the job.

```yaml
jobs:
  verify:
    uses: stackgenhq/cce-action/.github/workflows/lens-verify.yml@v1
    with:
      fixture: testdata/lens-fixture
      current: current.yaml
      candidate: candidate.yaml
      language: AUTO
      fail-regression: true
```

Example: <https://github.com/stackgenhq/cce-action/blob/main/examples/lens-verify.yml>

## Custom lenses

A lens is YAML that teaches CCE to recognize internal SDKs, legacy clients, or organization-specific patterns. Local checkout lenses are hashed automatically. HTTPS lenses require `lens-sha256`; non-HTTPS remote URLs are rejected.

```yaml
- uses: actions/checkout@v4
- uses: stackgenhq/cce-action@v1
  with:
    language: AUTO
    lens: .cce/internal-platform.yaml
    filter: all
    lens-required: true
```

Use `filter: all` for custom providers such as `TECH_DEBT`. `lens-required: true` compares against a built-in baseline and fails when the lens adds no unique operations. Outputs include `lens-file-sha256` and `lens-new-operation-count`. `gaps-path` lists the calls neither the lens nor the built-in catalog mapped, which is a good starting point for the next lens rule.

## Requirements and common inputs

- Linux (`ubuntu-latest`, `amd64` / `arm64`) or macOS (`macos-latest`, `amd64` / `arm64`) runner; no Docker daemon is required for default installs (`scripts/install-cce.sh` downloads the static binary tarball over TLS 1.2+ and verifies its SHA-256 digest against `scripts/cce-checksums.txt` before extraction).
- CCE 0.0.59 (default release, verified by SHA-256 and SLSA build provenance) for self-contained E-SBOM rows (`mapping_source`, `commit`, `lens_file_sha256`), Kubernetes RBAC (`--format k8s-rbac`), OpenSSF Gemara Layer 4 evaluation logs (`--format gemara-log`), and native three-plane reconciliation (`cce reconcile --esbom ... --granted ... --runtime ...`).
- `path`: directory to scan; defaults to `.`.
- `language`: `AUTO`, `GO`, `PYTHON`, `JAVA`, or `JAVASCRIPT`.
- `filter`: `cloud` or `all`.
- `output-dir`: report directory; defaults to `cce-results` for scans.
- `scan-timeout`: optional wall-clock limit for large scans.
- `image`: optional CCE image override; action releases default to the CCE version their self-tests exercised.

For large repositories, scan a subdirectory or set `scan-timeout` so CI remains bounded.

## Important boundaries

- Static analysis can miss dynamic, reflected, or unrecognized wrapped calls.
- An empty report does not prove that no Cloud APIs or permissions are used.
- IAM access requests are review input, not ready-to-deploy policies.
- Reviewers remain responsible for resource scope, runtime needs, and final approval.
- Field diagnostics are disabled unless `diagnostics: true` is explicitly set; otherwise the action passes `DO_NOT_TRACK=1` to the CLI.
- Unmapped cloud-shaped calls are written to a local `cce-gaps.json` (output `gaps-path`) when the installed CLI supports it. The file never leaves your workflow artifacts; share it in a [cce-action issue](https://github.com/stackgenhq/cce-action/issues) if you want a mapping added.

## References

- [GitHub Marketplace](https://github.com/marketplace/actions/stackgen-cce-scan)
- [Action repository](https://github.com/stackgenhq/cce-action)
- [Complete inputs and outputs](https://github.com/stackgenhq/cce-action#inputs)
- [CCE documentation](https://appcd-dev.github.io/cce/)
- [Plain-language lens guide](https://appcd-dev.github.io/cce/guides/lenses/)
- [Known CCE limitations](https://appcd-dev.github.io/cce/reference/known-limitations/)
- [LLM site index](llms.txt)
