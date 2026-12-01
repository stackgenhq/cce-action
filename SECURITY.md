# Security Policy

## Supported Versions

We actively maintain and test the latest `v1` major tag and the latest `v0.3.x` release line.

| Version | Supported |
| ------- | --------- |
| `v1` / `v0.3.x` | :white_check_mark: |
| `< v0.3.0` | :x: |

## Security Design Invariants

`stackgenhq/cce-action` enforces the following supply-chain guardrails by default:

1. **Pinned CLI Image**: Each release defaults to the exact `ghcr.io/stackgenhq/cce` image version tested by its CI self-test suite (currently `0.0.58`) rather than a floating `latest` tag.
2. **SHA-256 Content-Pinned Lenses**: Local custom lenses are SHA-256 hashed automatically (`--mapper-sha256`), and remote `https://` lenses require an explicit `lens-sha256` input. Non-HTTPS remote URLs and digest mismatches fail closed before rules load.
3. **Strict Fail-Closed Role Derivation**: GCP IAM (`gcp-iam.yaml`) and Azure RBAC (`azure-rbac.json`) exports run in strict catalog mode (never passing `--allow-inferred`). If any operation requires heuristic inference, role generation fails closed while preserving `scan.json` and `esbom.json` for human review.
4. **Diagnostics Off by Default**: Unmapped method signature diagnostics (`diagnostics: false`) are disabled unless explicitly opted in.
5. **Safe Fork PR Handling**: Reusable PR review workflows skip sticky comment and SARIF publication when triggered from fork pull requests where `GITHUB_TOKEN` lacks write permissions.

## Reporting a Vulnerability

Please **do not** report security vulnerabilities through public GitHub issues.

- Use [GitHub Private Vulnerability Reporting](https://github.com/stackgenhq/cce-action/security/advisories/new) on this repository, or
- Email **security@stackgen.com** with reproduction details and affected workflow/input configurations.

We will acknowledge receipt within 48 hours and coordinate disclosure and remediation once a fix is released.
