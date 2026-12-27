# AWS CodePipeline

Orchestrates a release: detects a change, runs checks, waits for approval, deploys, and can roll back.

## Architecture

```
GitHub (CodeConnections)
        |
        v
      Build ----+--> pipeline-lab-test  (page check)
        |       +--> pipeline-lab-scan  (secret check)   [parallel]
        v
  Manual approval
        |
        v
   Deploy to S3 (private bucket)
```

## Key concepts

| Concept | Meaning |
|---|---|
| Stage | A gate in the release; a failure stops later stages |
| Action group | Actions placed side by side run in parallel |
| Artifact | Files passed between stages through an S3 artifact bucket |
| CodeConnections | GitHub access through an app, with no stored personal access token |
| V2 pipeline | Adds trigger filters, variables, stage conditions and rollback |
| Execution mode | `Queued`: runs wait their turn instead of replacing each other |

## Lab setup

- Region: `us-east-2`
- Source: this repo, branch `main`, GitHub app limited to this repo
- Deploy target: S3 bucket with Block Public Access on
- Trigger: push to `main`, only for these paths:
  - `05-devsecops-pipeline/codepipeline/index.html`
  - `05-devsecops-pipeline/codepipeline/buildspec-test.yml`
  - `05-devsecops-pipeline/codepipeline/buildspec-scan.yml`

For real services, use folder patterns such as `services/payments/**` plus shared libraries.

## Build specs

- `buildspec-test.yml`: fails if the page has no `<h1>`, and outputs `index.html`
- `buildspec-scan.yml`: fails if an access key ID pattern is found, using `grep -q` so the match is never printed

## What I tested

| Test | Result |
|---|---|
| Clean commit | Build and scan passed, deployed after approval |
| Fake access key in the page | Scan failed; approval and deploy never ran |
| Rejected approval | Release stopped before deploy |
| Stage rollback | Deploy stage returned to the earlier version |

## Problems I hit

**1. `AccessDenied` on `codebuild:StartBuild`**
I added a CodeBuild action by editing the pipeline, and the pipeline role did not cover the new project.
Fix: inline policy allowing `codebuild:StartBuild` and `codebuild:BatchGetBuilds` on that project only.

**2. `AccessDenied` on `logs:CreateLogStream`**
Both CodeBuild projects were using one service role, which did not allow the log stream for the test project.
Fix: inline policy for `logs:CreateLogGroup`, `logs:CreateLogStream` and `logs:PutLogEvents` on `log-group:/aws/codebuild/pipeline-lab-*`.

**3. A "docs" commit still started the pipeline**
`git add .` also staged a buildspec. A push triggers the pipeline if any changed file matches the filter.

**4. The secret scanner printed the secret**
`grep -n` wrote the matched line into CloudWatch Logs. Changed to `grep -q`.

## Security takeaways

- Give each CodeBuild project its own service role
- Scope pipeline permissions to specific project ARNs
- A scanner must not log what it finds
- A leaked secret stays in Git history after a revert, so rotate it
- A regex check is a teaching gate, not a full secret scanner
- A rollback changes the deployment, not the repo; follow it with `git revert`

## Cleanup

Delete the pipeline first, then the CodeBuild projects, deploy bucket, pipeline artifacts, log groups, IAM roles and policies, and the GitHub connection.

## Cost

V2 pipelines bill per action execution minute, with a monthly free allowance. Manual approval is not charged. CodeBuild and S3 bill separately.