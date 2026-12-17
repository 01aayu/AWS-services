# AWS Security Hub CSPM

Phase 4: Security

## Overview

AWS Security Hub CSPM (Cloud Security Posture Management) continuously checks your AWS resources against security standards and collects findings from other AWS security services in one place. Where GuardDuty answers "is something malicious happening right now?", Security Hub CSPM answers "is anything misconfigured?".

Security Hub was renamed Security Hub CSPM when AWS expanded Security Hub into a broader unified cloud security service. This lab uses the CSPM capability only, so no Inspector or other paid add-ons were enabled.

## Key concepts

| Concept | Meaning |
|---|---|
| Standard | A collection of controls, such as AWS Foundational Security Best Practices (FSBP), CIS, NIST 800-53 or PCI DSS |
| Control | One security check, for example "root user should have MFA" |
| Finding | The result of a control against one resource. One control can produce many findings, one per failing resource |
| Severity | Critical, High, Medium or Low, taken from the control's definition, not from how exposed the account actually is |
| Workflow status | New, Notified, Suppressed or Resolved. Used to record what was decided about a finding |
| Compliance status | Passed or Failed. Controls show "No data" until the first evaluation finishes |

## Why AWS Config is required

CSPM does not inspect resources directly. It reads configuration records kept by AWS Config and evaluates them with Config rules. Without a Config recorder, there is nothing to check. When a standard is enabled, CSPM creates its own service-linked Config rules, with names starting with `securityhub-`.

Think of Config as a security camera that records every resource's settings, and CSPM as the inspector who checks those recordings against a checklist.

## Lab setup

Region: `us-east-2`. Identity: console admin user.

### Step 1: AWS Config (manual setup)

- Recording strategy: all current and future resource types, including global resources (IAM)
- Recording frequency: continuous
- IAM role: AWS Config service-linked role
- Delivery: new S3 bucket created by Config, no SNS topic
- Rules: none selected, because CSPM creates its own

Verified by opening Config, then Resources, choosing the resource type `EC2 SecurityGroup` and clicking Look up. The Resources page shows nothing until a type is selected.

### Step 2: Enable Security Hub CSPM

- Enabled the AWS Foundational Security Best Practices standard only
- Left CIS, NIST 800-53 and PCI DSS off to keep the check count and noise down
- No cross-Region aggregation, since only one Region is used

The console showed "No data" for controls and a "security score requested" message at first. The `securityhub-` rules appeared in Config within minutes, and the first findings appeared roughly 15 to 30 minutes after enabling.

## Results

53 findings in `us-east-2`:

| Severity | Count |
|---|---|
| Critical | 4 |
| High | 11 |
| Medium | 35 |
| Low | 3 |

The 53 findings were not 53 separate problems. One control creates one finding per failing resource, and several findings shared a single root cause.

### Critical findings

| Control | What it checks | Assessment |
|---|---|---|
| KMS keys should not be deleted unintentionally (x2) | Fails for any customer-managed key in Pending deletion state | Expected. These were my own lab keys, deliberately scheduled for deletion |
| Hardware MFA should be enabled for the root user | Wants a hardware MFA device, not a virtual authenticator app | Real gap by best practice, accepted risk for a learning account |
| SSM documents should have the block public sharing setting enabled | Account setting that stops SSM documents being shared publicly | Real, free and safe to fix |

### High findings

| Control | Assessment |
|---|---|
| VPC default security groups should not allow inbound or outbound traffic (x3) | Real. One finding per VPC. The default group should have no rules at all |
| Block public access settings should be enabled for EBS snapshots | Real, free and safe to fix |
| CloudTrail should have at least one multi-Region trail with read and write management events | Real gap. Only the 90-day event history was in use, with no trail storing events. Closed by the CloudTrail lab in Phase 6 |
| GuardDuty should be enabled | Caused by GuardDuty being disabled after its own lab cleanup |
| Inspector EC2, ECR, Lambda standard and Lambda code scanning should be enabled (x4) | Inspector had not been enabled yet. Covered in its own lab |
| ECS task definitions should use a read-only root filesystem | Lab leftover from the Nginx task. The fix is `readonlyRootFilesystem: true`, but stock Nginx needs writable paths mounted |

### Fixes applied

- Enabled **Block public sharing** for SSM documents (Systems Manager account setting)
- Enabled **Block public access for EBS snapshots** (EC2 account setting)

Both are account-level settings with no cost and no downside here. They are checked periodically, so the findings may take a while to move to Passed. The default security group rules, the Medium findings and an EventBridge alert were not done in this lab; the alert path was already built in the GuardDuty lab.

## Lessons learned

- **Security Hub depends on Config.** The first results take time because Config has to record resources before CSPM can evaluate them.
- **Cleanup creates findings.** Scheduling KMS keys for deletion, disabling GuardDuty and not enabling Inspector all showed up as failed controls. A finding is not automatically a vulnerability.
- **Severity is generic.** A Critical rating comes from the control definition. A Critical finding on a lab key pending deletion is very different from the same finding in production.
- **One control, many findings.** The default security group control produced one finding per VPC. Triage by control first, then by resource.
- **Suppress with a reason.** Suppressing a finding with a note records that someone reviewed it and decided, which is the audit trail a real team needs.
- **Config's Resources page needs a filter.** It looks empty until a resource type is chosen and Look up is clicked.

## Security considerations

- Config's continuous recording is billed per configuration item recorded. CSPM has a 30-day free trial per account per Region and a free tier of finding ingestion events.
- Config's delivery bucket stores a history of your resource configurations, so treat it as sensitive.
- Account IDs and key IDs in findings should be redacted before sharing screenshots.

## Cleanup

- [ ] Disable Security Hub CSPM (Security Hub, Settings, General)
- [ ] Confirm the `securityhub-` rules are gone from Config, Rules
- [ ] Stop the Config recorder, then delete the delivery channel and the recorder (console, or `aws configservice` commands with `--region us-east-2`)
- [ ] Empty and delete the Config S3 bucket
- [ ] Verify: Security Hub shows Get started again, Config shows no recorder or rules, bucket deleted

The SSM and EBS public access settings stay enabled.

## Interview takeaways

- CSPM evaluates configuration through AWS Config rules, so Config must be recording.
- GuardDuty is threat detection, Inspector is vulnerability scanning, Macie is sensitive data discovery in S3, Config is configuration history, and Security Hub aggregates their findings.
- A finding has a severity and a workflow status. Suppression with a documented reason is how accepted risks are recorded.
- Hardware MFA for root is the standard in regulated environments.

## Next

Amazon Inspector (vulnerability scanning for EC2, ECR and Lambda), then WAF/Shield, Macie and Access Analyzer.