# IAM Access Analyzer

## Overview

IAM Access Analyzer answers one question: **who outside my account can reach this resource?** It uses automated reasoning to read resource policies and role trust policies and proves whether access from outside the zone of trust is possible. It does not wait for traffic or for an exploit. It also validates policies while you write them.

| Capability | What it does | Cost |
|---|---|---|
| External access analyzer | Finds resources shared outside the account or organization | Free |
| Policy validation | Checks policy JSON for errors, security warnings, warnings and suggestions | Free |
| Unused access analyzer | Finds unused roles, users, keys and permissions | Paid (reviewed only, not enabled) |

## Key concepts

- **Zone of trust**: the account (or organization) the analyzer treats as "inside". Anything else is external.
- **Finding**: one proven path of external access to one resource, with the principal, action, access level and condition.
- **Status**: Active (exposure exists), Resolved (exposure removed and confirmed by a rescan), Archived (reviewed and accepted).
- **Archive rule**: criteria that auto-archive matching new findings.
- **Policy validation severity levels**: Error, Security warning, Warning, Suggestion.

## Lab environment

- Region: `us-east-2`
- Identity: `aayush-admin` (console)
- Resources: one external access analyzer, one SQS standard queue

## Lab steps

### 1. Create the analyzer

Created an external access analyzer with the current account as the zone of trust. Baseline result: **0 active findings**, confirming that nothing from earlier labs was shared outside the account.

### 2. Try to create an externally trusted role

Tried a role trust policy naming a made-up account ID:

```json
"Principal": { "AWS": "arn:aws:iam::111122223333:root" }
```

IAM rejected it: `Invalid principal in policy`. IAM verifies that the account in a role trust policy exists. A trust policy with `"Principal": "*"` was also flagged by validation: **Role Trust Policy Unsupported Wildcard In Principal**. Role trust policies do not support a bare wildcard principal.

### 3. Create a public resource and read the finding

Resource policies on SQS do allow `"Principal": "*"`, so a test queue got a public send policy:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "PublicSend",
      "Effect": "Allow",
      "Principal": "*",
      "Action": "sqs:SendMessage",
      "Resource": "arn:aws:sqs:us-east-2:<ACCOUNT_ID>:aa-lab-queue"
    }
  ]
}
```

Result: one finding of type SQS queue.

| Field | Value |
|---|---|
| External principal | All principals |
| Public access | Yes |
| Access level | Write |
| Action | `sqs:SendMessage` |
| Condition | None |

The finding was generated from the policy alone. Nothing sent a message to the queue.

### 4. Fix and rescan

Changed the principal to the account's own root:

```json
"Principal": { "AWS": "arn:aws:iam::<ACCOUNT_ID>:root" }
```

After saving, the finding stayed **Active** until the analyzer re-evaluated it. After a **Rescan**, the status changed to **Resolved**.

### 5. Policy validation

Pasted a deliberately flawed policy into the IAM policy editor (not saved):

| Line | Check | Severity | Meaning |
|---|---|---|---|
| 6-7 | PassRole With Star In Resource | Security warning | `iam:PassRole` on `*` lets a principal hand any role to a service, which is a privilege escalation path |
| 11 | Invalid Action | Error | `s3:GetObjects` does not exist (the action is `s3:GetObject`), so the statement would grant nothing |

Fixes applied:

- Corrected the action to `s3:GetObject`.
- Scoped `iam:PassRole` to a specific role ARN and added a condition:

```json
{
  "Effect": "Allow",
  "Action": "iam:PassRole",
  "Resource": "arn:aws:iam::<ACCOUNT_ID>:role/<ROLE_NAME>",
  "Condition": {
    "StringEquals": { "iam:PassedToService": "ec2.amazonaws.com" }
  }
}
```

Both messages cleared. A broad `ec2:*` statement was **not** flagged, because validation only reports specific known-risky patterns.

### 6. Archive rule

Created an archive rule scoped to one resource (the queue ARN). The console warned that the rule would also archive **public** findings unless "Public access is false" is added to the criteria. For the lab the rule was kept to a single resource without that filter. An archived finding was not confirmed in the new console UI, so that part of the demonstration is unverified.

## Lessons learned

- Findings come from policy analysis, not traffic, so a resource can be flagged the moment its policy is saved.
- A fix does not change the finding status until the analyzer rescans.
- **Resolved** means the exposure is gone. **Archived** means someone accepted it. The two are not the same.
- Role trust policies are validated for real account existence and do not accept a bare `*` principal. Resource policies on services like SQS do.
- Policy validation catches specific mistakes (invalid actions, `PassRole` with `*`), not every over-permissive policy. `ec2:*` passed without a flag.
- Archive rules should be narrow and include `Public access is false` in real environments, so a policy change that makes something public still surfaces.

## Security best practices

- Create an external access analyzer in every region in use and in the organization's management or delegated admin account.
- Route findings to alerts through EventBridge so new exposure is noticed.
- Scope `iam:PassRole` to specific role ARNs and add `iam:PassedToService`.
- Review archive rules periodically, since they hide findings by design.
- Run unused access analysis in accounts with many long-lived roles and users.

## Cleanup

- Deleted the SQS queue
- Deleted the archive rule
- Deleted the analyzer
- Confirmed no custom policy was saved from the validation test

## Interview questions

1. How does Access Analyzer differ from GuardDuty and Security Hub?
2. Why can a finding exist for a resource nobody has accessed?
3. What is the difference between Resolved and Archived?
4. Why is `iam:PassRole` on `*` considered dangerous?
5. Why shouldn't an archive rule be written broadly?