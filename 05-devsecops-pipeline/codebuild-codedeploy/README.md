# AWS CodeBuild and CodeDeploy

## Overview
A CI/CD lab that builds and tests a Docker image with CodeBuild, stores it in ECR, and deploys it to EC2 with CodeDeploy, with automatic rollback.

## Architecture
```
GitHub ──► CodeBuild ──► ECR (image)
              │
              └──► S3 (app.zip) ──► CodeDeploy ──► EC2 (Docker)
```

| Component | Purpose |
|---|---|
| CodeBuild | Builds, tests and pushes the image on a temporary machine |
| ECR | Stores the image, with immutable tags and scan on push |
| S3 | Holds the deployment bundle (`app.zip`) |
| Parameter Store | Keeps configuration values out of Git |
| CodeDeploy | Deploys to EC2, validates and rolls back |
| IAM roles | Temporary credentials, no stored access keys |

## Folder structure
```
codebuild-codedeploy/
├── buildspec.yml
├── app/
│   ├── Dockerfile
│   └── index.html
└── codedeploy/
    ├── appspec.yml
    └── scripts/
        ├── start.sh
        └── validate.sh
```

## Key concepts
- **`buildspec.yml`** tells CodeBuild what to run: `pre_build`, `build`, `post_build`, `artifacts`.
- **`appspec.yml`** tells CodeDeploy which files to copy and which hooks to run.
- **`image_uri.txt`** is generated at build time and tells the server which image to pull.
- **`post_build` runs even if `build` fails**, so the push is guarded with `CODEBUILD_BUILD_SUCCEEDING`.
- **Privileged mode** is required to build Docker images in CodeBuild.

## Lab steps
1. Created an ECR repository and a `SecureString` parameter `/codebuild-lab/greeting`.
2. Created a CodeBuild project from the public GitHub repo, with a new service role.
3. Saw the first build fail, then added a least-privilege inline policy.
4. Configured S3 artifacts (Zip, namespaced by Build ID).
5. Created an EC2 role and a CodeDeploy service role.
6. Launched an Amazon Linux 2023 instance with Docker and the CodeDeploy agent, managed through Session Manager (no SSH).
7. Created an in-place deployment group with rollback on failure, and deployed.

### EC2 user data
```bash
#!/bin/bash
dnf install -y docker
systemctl enable --now docker
cd /tmp
curl -fO https://aws-codedeploy-us-east-2.s3.us-east-2.amazonaws.com/latestv2/install
chmod +x install
./install auto
```

## IAM permissions

| Role | Permissions |
|---|---|
| CodeBuild service role | Generated base policy, `ssm:GetParameters` on `/codebuild-lab/*`, ECR push to one repository |
| EC2 instance role | `AmazonSSMManagedInstanceCore`, `AmazonEC2ContainerRegistryReadOnly`, `s3:GetObject` on the artifact bucket |
| CodeDeploy service role | `AWSCodeDeployRole` |

## Failure tests

| Test | Change | Result |
|---|---|---|
| Build gate | Broke the page text | `BUILD` failed, image not pushed |
| Deployment rollback | Broke the check in `validate.sh` | `ValidateService` failed, CodeDeploy rolled back to the last good revision |

## Troubleshooting

| Problem | Cause | Fix |
|---|---|---|
| `AccessDeniedException` on `ssm:GetParameters` | Service role had no permission for the parameter | Added an inline policy |
| `Access token not found ... server type github` | Webhook enabled without a GitHub connection | Used **Public repository** without a webhook |
| `codedeploy-agent.service could not be found` | Wrong installer path (`/latest/`) | Used `/latestv2/install` |
| Deployment failed with "too many individual instances failed" | EC2 instance was stopped | Started the instance and redeployed |
| Broken `validate.sh` still deployed successfully | A push does not start a build here, so the change was not in the deployed bundle | Started a new build and deployed its `app.zip` |

## Security practices
- No access keys or passwords in the repository.
- ECR login uses short-lived tokens from the IAM role.
- Port 80 restricted to a single IP and no SSH.
- Immutable image tags made of commit ID and build number.

## Cleanup
Terminate the EC2 instance and delete its security group, the CodeDeploy application, CodeBuild project, ECR repository, S3 bucket, parameter, CloudWatch log group, IAM roles and lab policies.

## Next
CodePipeline, to trigger build and deploy automatically on every push.