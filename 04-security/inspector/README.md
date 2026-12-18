# Amazon Inspector

## What it is

Amazon Inspector is a managed vulnerability scanner. It continuously checks EC2 instances, ECR container images and Lambda functions for known CVEs (and EC2 for unintended network exposure), and gives each finding an Inspector score, which is the CVSS base score adjusted for the environment.

## Why it matters (DevSecOps view)

- Scanning is continuous: new CVEs are matched against resources already deployed, not only at build time.
- ECR enhanced scanning scans on push, so it can act as a gate in an image pipeline.
- EC2 scanning is agent-based (SSM), so there is no network scanner to run and no inbound ports to open.
- Findings carry context (exploit available, fix available, fixed-in version) that lets you prioritise instead of chasing raw severity.

## Lab environment

- Region: `us-east-2`
- Identity: `aayush-admin` (console), `aayush-cli` (image push)
- Resources: one `t3.micro` Amazon Linux 2023 instance in the default VPC, ECR repo `learning/hello-app`

## What I built

1. Enabled Inspector in the console (EC2, ECR and Lambda scanning on).
2. Created an EC2 role with `AmazonSSMManagedInstanceCore`, launched an Amazon Linux 2023 instance with no key pair and a security group with no inbound rules.
3. Confirmed the instance appeared in Inspector's inventory with status **Scanning**.
4. Pushed `nginx:1.25` into the ECR repo under a new tag (tag immutability was on, so an existing tag could not be reused) and let enhanced scanning pick it up.
5. Opened a Critical finding and read it end to end.

## Results

### EC2 (Amazon Linux 2023)

- The instance was discovered and showed **Scanning**.
- No findings at the last check. A fresh, patched AMI is expected to be clean.
- No inbound rules were needed: Inspector reads the package inventory through SSM, not over the network.

### ECR (`nginx:1.25`)

| Severity | Count |
|----------|-------|
| Critical | 28 |
| High | 144 |
| Medium | 142 |

This is very close to the roughly 320 findings basic scanning reported for the same image earlier. The totals are similar because both use the same CVE data. What enhanced scanning adds is context per finding.

### Reading one finding: CVE-2025-9230 (openssl)

- CVSS v3 (NVD): 9.8, Inspector score: 9.8 (no environmental adjustment).
- Installed `3.0.11-1~deb12u2`, fixed in `3.0.17-1~deb12u3`.
- Fix available: yes. Exploit available: **No**.
- Remediation is to replace the image with one built on a newer base, not to patch the running container.

## Key learnings

- A 9.8 with no known exploit ranks below a lower score with a public exploit. The **exploit available** and **fix available** flags matter as much as severity.
- Fixes for container findings come from rebuilding or re-pulling the base image, because containers are immutable.
- Enhanced scanning needs a new tag to rescan when tag immutability is on.
- Findings counts are nearly identical between basic and enhanced scans of the same image; the value is in the added context and continuous rescanning.
- An SSM-based scan means an EC2 instance can be scanned with zero inbound security group rules.

## Skipped / not covered

- Lambda scanning
- Suppression rules
- Comparing against a newer base image (`stable-alpine`)
- Counts for the exploit-plus-fix filter

## Cleanup

- Terminated the EC2 instance, deleted the instance role and security group.
- Deleted the test images from ECR.
- Disabled Inspector; confirmed the ECR registry scanning configuration returned to Basic.

## Cost

Inspector has a free trial per scan type; the lab ran well within it and Inspector was disabled at the end.