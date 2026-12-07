# Contributing to StackGen CCE Scan (`cce-action`)

Thank you for contributing to `stackgenhq/cce-action`!

## Repository Layout

- `action.yml`: Root composite action (`StackGen CCE Scan`) published to the [GitHub Marketplace](https://github.com/marketplace/actions/stackgen-cce-scan).
- `access-request/action.yml`: Sub-action that produces commit-pinned `cce-access-request/v1` artifacts.
- `quickstart/action.yml`: Sub-action that generates a first-run Cloud API BOM, HTML report, SARIF, lens lockfile, and suggested CI workflow.
- `lens-verify/action.yml`: Sub-action that executes deterministic Gate 0 lens regression checks (`cce lens verify`).
- `.github/workflows/`: Reusable workflows (`scan.yml`, `pr-review.yml`, `access-request.yml`, `quickstart.yml`, `lens-verify.yml`), CI (`self-test.yml`), and release automation (`release.yml`).
- `scripts/`: Bash orchestration scripts invoked by the composite actions.
- `tests/strict-policy-export.sh`: Deterministic verification that GCP IAM and Azure RBAC role exports fail closed when any operation lacks an exact catalog mapping.

## Development & Verification Guidelines

1. **Keep security defaults fail-closed**:
   - Field diagnostics must remain off by default (`diagnostics: "false"`), with `DO_NOT_TRACK=1` passed to the CLI unless the caller opts in.
   - New CLI flags must be feature-detected (`cce --help | grep -q -- '--flag'`) so older pinned CLI versions keep working.
   - Remote custom lenses must use `https://` and require an explicit `lens-sha256` digest pin.
   - GCP IAM and Azure RBAC policy exports must never pass `--allow-inferred`.
   - Pull-request review workflows must skip sticky comment and SARIF writes on untrusted fork PRs where the token cannot safely write.
2. **Run tests**:
   - With `cce` on your `PATH`, run:
     ```bash
     bash tests/strict-policy-export.sh
     ```
   - Every pull request runs `.github/workflows/self-test.yml`, which dogfoods the composite action, JavaScript and Python fixtures, reusable workflows, custom lens SHA-256 pinning, tamper rejection, `access-request`, `quickstart`, and `lens-verify` (Gate 0).
3. **Commit messages**:
   - Use Conventional Commits (`feat:`, `fix:`, `docs:`, `chore:`). `.github/scripts/classify-commits.py` derives the next semantic version and release notes from commit subjects since the last tag.
