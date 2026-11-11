# Amazon ECR (Elastic Container Registry)

## What it is

ECR is AWS's managed, private container image registry. You build an image locally, push it to a repository in your account, and services like ECS/Fargate pull it from there using IAM, with no registry server to run.

- **Registry:** one per account per region, at `<ACCOUNT_ID>.dkr.ecr.<region>.amazonaws.com`
- **Repository:** holds one image name (for example `learning/hello-app`)
- **Image:** identified by a **tag** (movable label) and a **digest** (`sha256:...`, the content fingerprint)

## Why it matters (DevSecOps view)

- Images are pulled with IAM identities, not shared passwords
- Scan on push gives a central vulnerability check regardless of who pushed
- Tag immutability and digest-based deploys give reproducible, verifiable deployments
- Lifecycle policies control storage growth and cost

## Environment

- Region: `us-east-2`
- Local build machine: Mac (Apple Silicon, arm64), Docker Desktop
- Console identity: `aayush-admin`; terminal identity: `aayush-cli`
- Target runtime: ECS Fargate (x86_64) in `test-vpc-2`

## Labs

### Lab 1: Create a repo and build an image

1. Created a private repository `learning/hello-app` in the Console with scan on push enabled.
2. Wrote a tiny Dockerfile (Nginx serving one static page) and built it for Fargate's architecture:

   ```bash
   docker build --platform linux/amd64 --provenance=false --sbom=false -t hello-app:v1 .
   ```

3. Tested it locally on port 8080 before pushing.

**Why:** an Apple Silicon Mac builds arm64 images by default, and Fargate defaults to x86_64. An image built natively would push fine but fail at runtime with `exec format error`. The provenance and SBOM flags are explained under Key learnings.

### Lab 2: Authenticate and push

```bash
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY=$ACCOUNT_ID.dkr.ecr.us-east-2.amazonaws.com
REPO=$REGISTRY/learning/hello-app

aws ecr get-login-password --region us-east-2 | docker login --username AWS --password-stdin $REGISTRY
docker tag hello-app:v1 $REPO:v1.1
docker push $REPO:v1.1
```

**Why:**
- ECR has no stored password. `get-login-password` returns a temporary token (valid 12 hours), and the Docker username is always `AWS`.
- Docker decides where to push from the image name, so tagging with the registry address is what routes the push to ECR.
- Layers already in the registry are skipped, so small changes push fast.

### Lab 3: Scan on push and triage

- Scanned the image built on `nginx:1.25` (Debian-based): **320 findings** (24 critical, 144 high, 127 medium, 20 low, 5 undefined).
- Rebuilt on `nginx:stable-alpine` and pushed as `v2`: **5 findings** (1 critical, 3 high, 1 medium).

| | `nginx:1.25` (Debian) | `nginx:stable-alpine` |
|---|---|---|
| Critical | 24 | 1 |
| High | 144 | 3 |
| Medium | 127 | 1 |
| Low / Undefined | 25 | 0 |
| **Total** | **320** | **5** |

**Why:** the finding count mostly measures how many OS packages the base image ships, not the risk of the app. Same app, same page, about 98% fewer findings from a slimmer base. Individual CVEs were not triaged in this lab.

### Lab 4: Digests, immutability and lifecycle

- Tag immutability is **on**. Re-pushing an existing tag is rejected, so a fix always gets a new tag.
- Listed digests with:

  ```bash
  aws ecr describe-images --repository-name learning/hello-app --region us-east-2 \
    --query 'sort_by(imageDetails,&imagePushedAt)[].[imageTags[0],imageDigest,imagePushedAt]' --output text
  ```

- Deleted the unscannable image index in the Console.
- Created a lifecycle policy and checked it with the Console preview first:

  ```json
  {
    "rules": [
      {
        "rulePriority": 1,
        "description": "Expire untagged images after 1 day",
        "selection": {
          "tagStatus": "untagged",
          "countType": "sinceImagePushed",
          "countUnit": "days",
          "countNumber": 1
        },
        "action": { "type": "expire" }
      },
      {
        "rulePriority": 2,
        "description": "Keep only the last 5 version-tagged images",
        "selection": {
          "tagStatus": "tagged",
          "tagPrefixList": ["v"],
          "countType": "imageCountMoreThan",
          "countNumber": 5
        },
        "action": { "type": "expire" }
      }
    ]
  }
  ```

**Why:** a tag is a movable label, but a digest identifies the exact bytes. Deploying by digest guarantees you run what you scanned. Immutability stops tag overwrites, but it doesn't stop deletion, so permissions on delete still matter.

### Lab 5: Run the image on Fargate from ECR

1. Created ECS cluster `ecr-lab-cluster` (Fargate only, nothing running until a task starts).
2. Created task definition `hello-ecr-task`: Fargate, Linux/X86_64, 0.25 vCPU / 0.5 GB, container port 80, image referenced by digest:

   ```
   <ACCOUNT_ID>.dkr.ecr.us-east-2.amazonaws.com/learning/hello-app@sha256:<DIGEST>
   ```

3. Ran the task in `test-vpc-2`, public subnet, public IP on, with a security group `ecr-sg` allowing inbound HTTP 80 from a single IP (`/32`).
4. Confirmed with `curl -s http://<TASK_PUBLIC_IP>`: the custom page was served from my own ECR image.

**Why:**
- The **task execution role** is the identity ECS uses to pull the image and write logs before the container starts. It is different from a task role, which is what the app's own code would use.
- With no NAT Gateway or VPC endpoints, a public IP is what lets the task reach ECR.
- Pulling by digest runs exactly the scanned image.

## IAM notes

`aayush-cli` has `AmazonEC2ContainerRegistryPowerUser`, which allows push and pull but not these actions:

| Denied action | Effect | Handled by |
|---|---|---|
| `ecr:StartImageScan` | Could not start a manual scan | Console as `aayush-admin` |
| `ecr:BatchDeleteImage` | Could not delete images from the CLI | Console as `aayush-admin` |
| `ecr:GetRegistryScanningConfiguration` | Could not read registry-level scan settings | Console as `aayush-admin` |

If scans are needed from the CLI later, scope an inline policy to one repository instead of widening to a broader managed policy:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["ecr:StartImageScan", "ecr:DescribeImageScanFindings"],
      "Resource": "arn:aws:ecr:us-east-2:<ACCOUNT_ID>:repository/learning/hello-app"
    }
  ]
}
```

## Key learnings

- **A scan can silently not happen.** The first scan attempt returned `ScanNotFoundException`, and a manual attempt returned `UnsupportedImageTypeException`. Docker BuildKit attaches provenance attestations by default, which turns the pushed artifact into an OCI image index, and ECR basic scanning rejects indexes. The push itself shows no error. Fixed with `--provenance=false --sbom=false`. A pipeline that assumes "scanned" without checking scan status would pass unscanned images.
- **Tag immutability works as designed.** Re-pushing `v1` failed with "tag is immutable", so the rebuilt image went out as `v1.1`.
- **A managed policy that sounds broad can still miss actions.** `AmazonEC2ContainerRegistryPowerUser` does not include scan, delete or registry-level read actions. Splitting push/pull (terminal identity) from destructive actions (Console identity) is a reasonable least-privilege outcome.
- **Architecture matters on Apple Silicon.** Build with `--platform linux/amd64` for default Fargate.
- **A raw vulnerability count measures the base image, not the app.** Switching to a slim base removed about 98% of findings.
- **Shell gotcha:** pasting a multi-line command with a trailing `\` can break in zsh if a space follows the backslash, giving `command not found`. Run it as one line.
- **Region mismatch:** the CLI default region was different from the lab region. ECR repositories are regional, so set the region explicitly.

## Not covered

- Triage of individual CVEs
- An arm64 image on a Graviton Fargate task
- Enhanced scanning (Amazon Inspector) and cross-region replication

## Cleanup

Order matters, billable resources first:

1. Stop the Fargate task
2. Delete the ECS cluster `ecr-lab-cluster`
3. Delete the security group `ecr-sg` (after the task is gone)
4. Deregister the task definition `hello-ecr-task`
5. Delete the CloudWatch log group for the task (stored logs are billed)
6. Delete the ECR repository, or keep it, since storage for a tiny image costs a fraction of a cent per month

## Cost notes

- ECR private storage is billed per GB-month; basic scanning is free
- Fargate is billed per second while a task runs, so stop tasks right after testing