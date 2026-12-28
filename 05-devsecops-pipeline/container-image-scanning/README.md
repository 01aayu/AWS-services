# Container Image Scanning

**Status:** ✅ Completed

Scans a container image for known vulnerabilities (CVEs) and fails the build before a risky image can ship. Tool: Trivy, run locally and in AWS CodeBuild.

## Core concepts

| Concept | Meaning |
|---|---|
| CVE | A publicly catalogued vulnerability |
| Report vs gate | A report only shows findings; a gate fails the build (`--exit-code 1`) |
| `--ignore-unfixed` | Skip findings that have no fix yet |
| Base image | Source of most OS package findings |

```
Dockerfile --> docker build --> trivy image --> pass (exit 0)
                                            \-> fail (exit 1)
```

## Files

```
app/Dockerfile   fixed image: unprivileged nginx on Alpine, non-root
app/index.html   test page
buildspec.yml    CodeBuild image gate
```

## Run it locally

Needs Docker. Run from this folder.

```bash
brew install trivy
docker build --pull --platform linux/amd64 -t scan-lab:good app
trivy image --severity CRITICAL --ignore-unfixed --exit-code 1 scan-lab:good
```

To see the gate fail, change the `FROM` line to `public.ecr.aws/nginx/nginx:1.25`, rebuild and rescan.

## Run it in CodeBuild

1. Fork this repo.
2. Create a CodeBuild project with your fork as the source.
3. Environment: **EC2** compute, image `amazonlinux-x86_64-standard`, **Privileged on**.
4. Buildspec: `05-devsecops-pipeline/container-image-scanning/buildspec.yml`
5. Start the build.

## Security practices

- Scanner version pinned and checksum verified. Trivy suffered a supply chain attack in March 2026, so avoid `latest`.
- Small base image, non-root user.
- A passing scan means no known fixable CRITICAL issues at that moment, not that the image is safe. Rescan regularly.

## Errors I hit

| Symptom | Root cause | Fix |
|---|---|---|
| Gate failed with exit code 1 on `nginx:1.25` (Debian 12.5) | Old base image with fixable CRITICAL CVEs | Moved to `nginx-unprivileged:stable-alpine` |
| CodeBuild `trivy` exit status 126 | Project used ARM Lambda compute, binary was x86 | Switched to EC2 with an x86_64 image |

## Cleanup

Delete the CodeBuild project, its IAM role and policies, and the `/aws/codebuild/<project>` log group. CodeBuild bills for build time.

## Further reading

- [Trivy documentation](https://trivy.dev/)