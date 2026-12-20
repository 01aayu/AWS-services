# Amazon Macie

## What it is

Macie is a regional AWS service that scans S3 for sensitive data (PII, financial data, credentials) and reports on bucket security posture (public access, sharing, encryption). It is a discovery tool: it reports and never blocks.

## Why it matters for DevSecOps

- Shows where sensitive data actually lives in S3, which is the starting point for any data protection control
- Findings can feed alerting and automation (EventBridge, Security Hub)
- Custom data identifiers cover data formats that only your organisation uses

## Lab overview

| Item | Value |
|---|---|
| Region | us-east-2 |
| Console identity | `aayush-admin` |
| CLI identity | `aayush-cli` (default profile on the Mac) |
| Lab bucket | `aayush-learning-s3-macie-<suffix>` |
| Data | Fake files only, no real data |

## What I built

1. Created a lab bucket and uploaded four fake files:
   - `customers.csv`: fake names, emails, SSN-style numbers and card numbers
   - `deploy-notes.txt`: AWS documentation example keys
   - `employees.txt`: made-up employee IDs in the format `EMP-######`
   - `clean-notes.txt`: a control file with no sensitive data
2. Enabled Macie in us-east-2 and disabled automated sensitive data discovery
3. Configured the discovery results repository: a new S3 bucket encrypted with a customer managed KMS key
4. Ran three one-time discovery jobs with the recommended managed data identifiers
5. Added a custom data identifier and ran a third job with it
6. Cleaned up

## Step by step

### 1. Enable Macie and review the inventory

- Macie only inventories buckets in the region it is enabled in. The S3 console showed 4 buckets, but Macie in us-east-2 showed 3, because one bucket lived in eu-north-1
- A new Macie account has automated sensitive data discovery enabled by default, with a 30-day free trial. It samples buckets on its own, which is why the summary showed a bucket as analyzed before I had run any job. I disabled it so my own jobs did the scanning

### 2. Discovery results repository

Macie will not run a job until it has a place to store results. It requires an S3 bucket and a KMS key.

- Findings (the summaries shown in the console) stay inside Macie
- The detailed per-object classification records (exact locations of occurrences) are written to the results bucket, encrypted with the CMK

The CMK key policy needs a statement that lets the Macie service use the key. Without it Macie rejects the key:

```json
{
  "Sid": "Allow Macie to use the key",
  "Effect": "Allow",
  "Principal": { "Service": "macie.amazonaws.com" },
  "Action": ["kms:GenerateDataKey", "kms:Encrypt"],
  "Resource": "*",
  "Condition": {
    "StringEquals": { "aws:SourceAccount": "<ACCOUNT_ID>" },
    "ArnLike": {
      "aws:SourceArn": [
        "arn:aws:macie2:us-east-2:<ACCOUNT_ID>:export-configuration:*",
        "arn:aws:macie2:us-east-2:<ACCOUNT_ID>:classification-job/*"
      ]
    }
  }
}
```

The `aws:SourceAccount` and `aws:SourceArn` conditions prevent the confused deputy problem: only Macie jobs and exports from my own account can use the key.

### 3. Discovery jobs

Jobs are billed per GB of uncompressed data analyzed and are not covered by the automated discovery free trial. The console shows a warning before the first job. My bucket held a few hundred bytes, so the cost was negligible.

| Job | Change | Result |
|---|---|---|
| Job 1 | Recommended identifiers | `Personal` on `customers.csv` (2 USA SSNs, High) |
| Job 2 | Added `cards.txt` | `Financial` on `cards.txt` (High), `Personal` on `customers.csv` (High) |
| Job 3 | Added custom identifier | Same two findings, plus `CustomIdentifier` on `employees.txt` |

Findings are per job and are not deduplicated, so the same file appears once per job that found it.

### 4. Custom data identifier

- Regular expression: `EMP-[0-9]{6}`
- Keyword: `Employee record` (reduces false matches by requiring the keyword near the ID)
- Tested in the Evaluate box before saving
- `employees.txt` produced no finding from the built-in detectors and a `CustomIdentifier` finding once the identifier was selected in Job 3

## What Macie caught and missed

| File | Result |
|---|---|
| `customers.csv` | SSN-style values detected (2). The four card numbers were not detected |
| `cards.txt` | One card number detected (line 1), the other skipped |
| `deploy-notes.txt` | No finding (AWS documentation example keys) |
| `employees.txt` | Detected only by the custom identifier |
| `clean-notes.txt` | No finding (expected) |

The card number detected in `cards.txt` was the non-famous number on line 1. The skipped numbers were all well-known test card numbers (`4111...`, `5555...4444`). My data is consistent with Macie ignoring famous test numbers, but I did not prove it, because keyword context differed between files.

## Lessons learned

- **Macie is regional.** It only sees buckets in the region it is enabled in, so counts can differ from the S3 console
- **Automated discovery is on by default** in a new account. Check the setting before assuming a job is the only thing scanning
- **A results repository (bucket plus KMS key) is mandatory** before any job can run, and the KMS key policy must explicitly allow Macie
- **Detection depends on context and format, not just the value.** Famous test card numbers were skipped, so they are a poor way to test a Macie setup. A clean scan is not proof that a bucket holds no sensitive data
- **Custom data identifiers fill the gaps** for organisation-specific formats
- **Findings are per job.** Re-running a job on the same bucket reports the same files again
- **Observed, not explained:** the `customers.csv` finding was High in Jobs 1 and 2 and Medium in Job 3. The data was identical, and the only difference was that Job 3 ran with the custom identifier selected

## Cost

- Job charge is based on uncompressed data analyzed; this lab used a few hundred bytes
- Automated sensitive data discovery has a separate 30-day free trial and was disabled
- Disabling Macie stops all Macie charges

## Cleanup

1. Disabled Macie (this also removes findings, jobs and the custom identifier)
2. Emptied and deleted the lab bucket
3. Emptied and deleted the Macie results bucket (as `aayush-admin`, since `aayush-cli` is scoped to `aayush-learning-s3-*` buckets)
4. Scheduled the CMK for deletion with a 7-day window
5. Removed the local lab folder

## Security notes

- All data was fake. The AWS example keys come from AWS documentation and are public
- No account IDs or real bucket names are included in this write-up