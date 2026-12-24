# Making a change

`main` is always releasable. Nobody pushes to it directly, including the owner.

1. **Branch** from an up-to-date `main`. Name it after the kind of change: `feat/`, `fix/`, `docs/`, `ci/` or `chore/`.
2. **Commit** small steps with a message that says what changes and why, such as `fix: pass the region under the name the AWS SDK reads`.
3. **Check** it locally: `make check` for policies, manifests and alerts, and `pytest` in `app/`.
4. **Open a pull request.** One topic each. All five checks must pass on top of the latest `main`.
5. **Squash and merge.** The pull request becomes one commit, and its branch is deleted.

To undo a change, revert its pull request. Argo CD applies the revert like any other change.

## Releasing

- **The app:** raise `app/VERSION` and the version in `gitops/apps/job-tracker/base/kustomization.yaml` in one pull request. Merging it publishes the image, and Argo CD rolls it out.
- **The platform:** tag `main` as `vMAJOR.MINOR.PATCH` with release notes. Raise the major version for a change that needs manual steps, the minor for a new feature, and the patch for a fix.

## Never commit

Terraform state, plan files, `terraform.tfvars` or `*.tfbackend`. Git ignores them, and CI scans for secrets.
