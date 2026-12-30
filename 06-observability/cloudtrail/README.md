# AWS CloudTrail

CloudTrail records API activity in an AWS account: **who** did **what**, **when**, and **from where**. CloudWatch shows how systems behave; CloudTrail shows who acted on them.

## Concepts

| Concept | Meaning |
|---|---|
| Event history | Last 90 days of management events, per Region, on by default |
| Trail | Delivers events to S3 for long-term retention |
| Management events | Control-plane actions (create a security group, list secrets) |
| Data events | Data-plane actions (`GetObject`, `PutObject`); off by default, billed |
| Digest files | Signed hashes of log files, used to detect tampering |

## Lab

Region: `us-east-2`

### 1. Event history
- Opened SSH (22) to `0.0.0.0/0` on an unattached security group and traced `AuthorizeSecurityGroupIngress`.
- Ran `aws secretsmanager list-secrets` with a user lacking permission and traced the `AccessDenied` event.

| Field | Tells you |
|---|---|
| `userIdentity` | Who made the call |
| `sourceIPAddress` | Where it came from |
| `userAgent` | Console, CLI or SDK |
| `requestParameters` | What was requested |
| `errorCode` | Why it failed |

`accessKeyId` starting with `AKIA` is a long-term key; `ASIA` is temporary.

### 2. Trail to S3
Created a multi-Region trail with management events (read and write) and log file validation enabled.

### 3. S3 data events
Enabled data events for one test bucket only, using the selector `resources.ARN startsWith arn:aws:s3:::<DATA_BUCKET>/`. Uploaded, downloaded and deleted a file; `PutObject`, `GetObject` and `DeleteObject` appeared in the trail logs.

```bash
zcat *.json.gz | jq -r '.Records[] | select(.eventName|test("^(Get|Put|Delete)Object$")) | [.eventTime,.eventName,.requestParameters.bucketName,.requestParameters.key] | @tsv'
```

### 4. Investigating with Athena
Created a table over the trail bucket and queried it.

```sql
-- Who touched a file?
SELECT eventtime, eventname, useridentity.arn, sourceipaddress
FROM <TABLE>
WHERE json_extract_scalar(requestparameters, '$.key') = 'secret.txt'
ORDER BY eventtime;

-- What was denied?
SELECT eventtime, eventsource, eventname, useridentity.arn, errorcode
FROM <TABLE>
WHERE errorcode LIKE '%Denied%' OR errorcode LIKE '%Unauthorized%'
ORDER BY eventtime DESC
LIMIT 20;

-- Who changed firewall rules?
SELECT eventtime, eventname, useridentity.arn, requestparameters
FROM <TABLE>
WHERE eventname IN ('AuthorizeSecurityGroupIngress','RevokeSecurityGroupIngress')
ORDER BY eventtime;
```

### 5. Log file validation
Modified one record in a delivered log file, re-uploaded it and ran:

```bash
aws cloudtrail validate-logs \
  --trail-arn arn:aws:cloudtrail:us-east-2:<ACCOUNT_ID>:trail/<TRAIL_NAME> \
  --start-time <START_TIME> --region us-east-2
```

Result: all digest files valid, tampered log files reported `INVALID: hash value doesn't match`.

## Gotchas
- Events take a few minutes to appear.
- Event history never shows data events.
- Event history filters on `Read-only = false` by default, hiding calls such as `ListSecrets`.
- S3 log folders and timestamps are in **UTC**.
- A trail records only from the time it is created.
- Running the tamper test twice altered two files, because "oldest by last modified" changes after an upload. Pin the object key in a variable and reuse it.

## Security takeaways
- Keep a multi-Region trail with validation enabled.
- Validation **detects** tampering; it does not prevent it. Use versioning, S3 Object Lock and a separate logging account.
- Enable data events selectively, for sensitive buckets.
- Watch for `AccessDenied` bursts and security group changes.

## Cost
- Event history: no charge.
- Trail: the first copy of management events to S3 has no CloudTrail charge; S3 storage is billed.
- Data events and Athena scans are billed by usage.

## Cleanup
1. Drop the Athena table.
2. Delete the trail **before** its bucket.
3. Empty and delete the trail bucket and the test bucket.
4. Delete the test security group.