# IaC and Secrets Scanning

**Status:** ✅ Completed

Catches insecure Terraform before anything is created, and committed secrets in Git history. Tools: Trivy (`config`) and Gitleaks.

## Core concepts

| Concept | Meaning |
|---|---|
| Shift left | Find problems in code, before deployment |
| IaC scanning | Static checks on Terraform and Dockerfiles |
| Staged scan | Blocks a secret before it is committed |
| History scan | Finds secrets already in past commits |

## Files

```
infra/main.tf    Terraform that passes the gate (never applied)
buildspec.yml    CodeBuild secrets and IaC gates
```

## IaC scan

Run from this folder.

```bash
brew install trivy gitleaks
trivy config --severity HIGH,CRITICAL --exit-code 1 infra
```

To see it fail, open SSH to `0.0.0.0/0` or remove `encrypted = true`.

| Check | Finding | Fix |
|---|---|---|
| AWS-0107 | SSH open to the world | Restrict the CIDR |
| AWS-0026 | Unencrypted EBS volume | `encrypted = true` |

## Secrets scan

Run from the repo root. The key is random and fake. Do not commit it.

```bash
printf 'aws_access_key_id = AKIA%s\n' "$(LC_ALL=C tr -dc 'A-Z2-7' </dev/urandom | head -c 16)" > fake-secret.txt
git add fake-secret.txt
gitleaks git --staged --redact -v .   # should report a leak
git restore --staged fake-secret.txt
rm fake-secret.txt

gitleaks git --redact -v .            # scan full history
```

If a real secret is ever pushed, **rotate it first**. Deleting the file does not remove it from history.

## Run it in CodeBuild

1. Fork this repo and create a CodeBuild project with your fork as the source.
2. Set **git clone depth to Full**, so Gitleaks sees the whole history.
3. Environment: EC2 compute, image `amazonlinux-x86_64-standard`.
4. Buildspec: `05-devsecops-pipeline/iac-secrets-scanning/buildspec.yml`
5. Start the build.

## Errors I hit

| Symptom | Root cause | Fix |
|---|---|---|
| `git add` said the folder was ignored | `.gitignore` rule `*secrets*` matched the folder name | Added a `!` exception for the folder |
| Secrets Manager lab folder was also ignored | Same rule; `!**/secrets-manager/**` did not re-include the folder itself | `!04-security/secrets-manager/` |
| `lstat .../infra: no such file or directory` | `main.tf` was created in the image scanning folder | `git mv` to the right folder |

## Cleanup

Delete the CodeBuild project, its IAM role and policies, and its log group. No Terraform resources exist, since nothing was applied.

## Further reading

- [Trivy misconfiguration scanning](https://trivy.dev/)
- [Gitleaks](https://github.com/gitleaks/gitleaks)