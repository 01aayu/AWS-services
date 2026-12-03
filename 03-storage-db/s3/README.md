# S3 (Simple Storage Service)

**Phase:** 03 - Storage & Database
**Status:** ✅ Completed

---

## 1. What it is & when to use it

S3 is AWS's object storage. I put files (objects) into buckets and address them by key, over HTTPS, and AWS handles durability and scale. There are no real folders: `logs/2026/a.txt` is one flat key and the console draws folders from the prefixes. I'd use it for backups, logs, static assets, build artifacts and data lakes, and anywhere I need cheap, durable storage that many services can read. I would not use it as a filesystem or for low-latency databases. That is EFS/EBS or RDS/DynamoDB territory. The main thing to get right is access control, because most S3 incidents are permission mistakes, not outages.

## 2. Core Concepts

- **Bucket and object:** a bucket name is globally unique and the bucket lives in one region. An object is key + data + metadata (+ version ID if versioning is on).
- **Default-private:** new buckets have Block Public Access on (all four settings), ACLs disabled (`BucketOwnerEnforced`) and default encryption with SSE-S3 (AES-256). New buckets also block SSE-C uploads by default.
- **Access evaluation:** an explicit Deny anywhere always wins. Otherwise an Allow is needed, and within one account an Allow in the identity policy **or** the bucket policy is enough. No Allow means an implicit deny.
- **Block Public Access:** a safety net that overrides policies and ACLs that would make a bucket public.
- **Versioning:** each write creates a new version. A normal delete adds a **delete marker** on top and keeps the data underneath. Removing the marker undeletes the object. Versioning can only be suspended, not turned off.
- **Lifecycle rules:** transition objects to cheaper storage classes and expire old versions. They are evaluated about once a day (around midnight UTC), so a saved rule does not act immediately.
- **Pre-signed URL:** a time-limited link that carries the signer's permissions. Anyone with the link can use it until it expires.
- **Folders are prefixes:** there are no real folders. `demo/logs/app-1.log` is one key, and the console groups keys by `/`. The console's "Create folder" button creates a real 0-byte placeholder object whose key ends in `/`.
- **Multipart upload:** large files are split into parts that upload in parallel and are stitched together at the end. The ETag of a multipart object ends in `-<part count>` and is **not** the MD5 of the file.
- **Storage class is set per object:** chosen at upload (`STANDARD`, `STANDARD_IA`, `GLACIER`, ...) or moved later by a lifecycle rule.

```
Request
  |
  +-- any explicit Deny (identity policy, bucket policy, SCP, boundary)? --> DENIED (explicit)
  |
  +-- Block Public Access / VPC endpoint policy / KMS permission not met? --> DENIED
  |
  +-- Allow in identity policy OR bucket policy (same account)?
        yes --> ALLOWED
        no  --> DENIED (implicit)
```

## 3. Hands-on Lab

Used the CLI-only user `aayush-cli` with a custom least-privilege policy, and the admin user for the IAM and console work. Region: us-east-2.

### Data-plane behaviors (documented behavior, not tested in this lab)
- **Prefixes, not folders:** `aws s3 ls` shows `PRE logs/`, and `list-objects-v2 --prefix demo/ --delimiter /` returns `CommonPrefixes`. S3 groups keys on request, so "renaming a folder" means copying every object under the prefix.
- **Console "Open" vs "Object URL":** on a private bucket, the Object URL returns an anonymous 403. The Open button works because the console generates a pre-signed URL (`X-Amz-...` parameters) with the signed-in user's credentials.
- **Re-uploading with versioning on:** the console re-uploads every file even if unchanged, and each upload creates a new version. `aws s3 sync` compares size and modified time and skips unchanged files.
- **Multipart ETag:** the CLI splits files over 8 MB into 8 MB parts. A script that compares the ETag with `md5sum` will wrongly report corruption on multipart objects.
- **Storage class at upload:** `aws s3 cp <file> s3://<bucket>/<key> --storage-class STANDARD_IA`. Standard objects show no explicit class in some listings.
- **Not covered yet:** SSE-KMS, S3 event notifications (S3 -> Lambda), static website hosting, replication, Object Lock / MFA Delete.

### Console steps
1. As the admin user, created the IAM policy `s3-learning-lab-policy` (JSON in the CLI section) and attached it to the CLI user.
2. Cleanup: S3 -> bucket -> **Empty** (removes all versions and delete markers), then **Delete**. `aws s3 rb --force` does not clean a versioned bucket.

### CLI steps
```bash
# 0. Identity check
aws sts get-caller-identity --query Arn --output text

# 1. First attempt as the CLI user: AccessDenied (no policy allowed it) -> see Errors table
aws s3 mb s3://aayush-learning-s3-<ACCOUNT_ID> --region us-east-2
BUCKET=aayush-learning-s3-<ACCOUNT_ID>

# 2. After attaching the scoped policy
aws s3 mb s3://$BUCKET --region us-east-2
aws s3 ls

# 3. Check the defaults on a new bucket
aws s3api get-public-access-block --bucket $BUCKET
aws s3api get-bucket-ownership-controls --bucket $BUCKET
aws s3api get-bucket-encryption --bucket $BUCKET
aws s3api get-bucket-versioning --bucket $BUCKET      # empty output = never enabled

# 4. Prove it is private from the outside (anonymous)
echo "hello s3" > hello.txt
aws s3 cp hello.txt s3://$BUCKET/hello.txt
curl -i https://$BUCKET.s3.us-east-2.amazonaws.com/hello.txt           # 403
curl -i https://$BUCKET.s3.us-east-2.amazonaws.com/does-not-exist.txt  # 403 too

# 5. Versioning, delete marker, recovery
aws s3api put-bucket-versioning --bucket $BUCKET --versioning-configuration Status=Enabled
echo "version 2" > hello.txt
aws s3 cp hello.txt s3://$BUCKET/hello.txt
aws s3api list-object-versions --bucket $BUCKET --query "Versions[].[Key,VersionId,IsLatest]" --output text
aws s3 rm s3://$BUCKET/hello.txt                       # adds a delete marker, nothing is destroyed
aws s3api get-object --bucket $BUCKET --key hello.txt out.txt     # NoSuchKey
aws s3api delete-object --bucket $BUCKET --key hello.txt --version-id <DELETE-MARKER-ID>   # undelete
aws s3api get-object --bucket $BUCKET --key hello.txt --version-id null old.txt   # original pre-versioning upload ("null" version)

# 6. Lifecycle rule (lifecycle.json below)
aws s3api put-bucket-lifecycle-configuration --bucket $BUCKET --lifecycle-configuration file://lifecycle.json
aws s3api get-bucket-lifecycle-configuration --bucket $BUCKET

# 7. Explicit deny in an identity policy (guardrail in my policy)
aws s3api put-public-access-block --bucket $BUCKET \
  --public-access-block-configuration BlockPublicAcls=false,IgnorePublicAcls=false,BlockPublicPolicy=false,RestrictPublicBuckets=false

- With versioning on, re-uploading unchanged files keeps both copies and doubles their storage until a lifecycle rule expires the old versions.
- Standard-IA and Glacier-class storage have a minimum billable object size (128 KB) and minimum storage duration charges, so tiering tiny or short-lived objects can cost more than leaving them in Standard.

# 8. Bucket policy: deny any non-HTTPS request (bucket-policy.json below)
aws s3api put-bucket-policy --bucket $BUCKET --policy file://bucket-policy.json
aws s3 ls s3://$BUCKET                                                       # works (HTTPS)
aws s3 ls s3://$BUCKET --endpoint-url http://s3.us-east-2.amazonaws.com      # explicit deny (HTTP)
aws s3 sync <local-folder> s3://<bucket>/<prefix>/
aws s3 ls s3://<bucket>/<prefix>/ --recursive
aws s3api list-objects-v2 --bucket <bucket> --prefix <prefix>/ --delimiter /
aws s3api head-object --bucket <bucket> --key <key>
aws s3 cp <file> s3://<bucket>/<key> --storage-class STANDARD_IA

# 9. Pre-signed URL: capture and quote the URL, then wait for it to expire
URL=$(aws s3 presign s3://$BUCKET/hello.txt --expires-in 60)
curl -s "$URL"        # prints the object
sleep 65
curl -s "$URL"        # AccessDenied: Request has expired

# 10. Confirm nothing weakened Block Public Access
aws s3api get-public-access-block --bucket $BUCKET
```

**`s3-learning-lab-policy`** (identity policy on the CLI user, scoped to lab buckets):
```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Sid": "ListAllBucketsForCli", "Effect": "Allow", "Action": "s3:ListAllMyBuckets", "Resource": "*" },
    { "Sid": "LabBucketsOnly", "Effect": "Allow", "Action": "s3:*",
      "Resource": ["arn:aws:s3:::aayush-learning-s3-*", "arn:aws:s3:::aayush-learning-s3-*/*"] },
    { "Sid": "GuardrailNoPublicAccessChanges", "Effect": "Deny",
      "Action": ["s3:PutBucketPublicAccessBlock", "s3:PutAccountPublicAccessBlock"], "Resource": "*" }
  ]
}
```

**`lifecycle.json`:**
```json
{
  "Rules": [
    { "ID": "clean-old-versions", "Status": "Enabled", "Filter": { "Prefix": "" },
      "NoncurrentVersionExpiration": { "NoncurrentDays": 1 },
      "Expiration": { "ExpiredObjectDeleteMarker": true },
      "AbortIncompleteMultipartUpload": { "DaysAfterInitiation": 7 } },
    { "ID": "tier-logs", "Status": "Enabled", "Filter": { "Prefix": "logs/" },
      "Transitions": [ { "Days": 30, "StorageClass": "STANDARD_IA" },
                       { "Days": 90, "StorageClass": "GLACIER" } ] }
  ]
}
```

**`bucket-policy.json`:**
```json
{
  "Version": "2012-10-17",
  "Statement": [
    { "Sid": "DenyInsecureTransport", "Effect": "Deny", "Principal": "*", "Action": "s3:*",
      "Resource": ["arn:aws:s3:::<BUCKET>", "arn:aws:s3:::<BUCKET>/*"],
      "Condition": { "Bool": { "aws:SecureTransport": "false" } } }
  ]
}
```

## 4. Infrastructure as Code

The lab was done with the CLI. This Terraform is the equivalent of the same setup. **Reference only, not applied in this lab.**

```hcl
resource "aws_s3_bucket" "lab" {
  bucket = "aayush-learning-s3-<ACCOUNT_ID>"
}

resource "aws_s3_bucket_public_access_block" "lab" {
  bucket                  = aws_s3_bucket.lab.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "lab" {
  bucket = aws_s3_bucket.lab.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "lab" {
  bucket     = aws_s3_bucket.lab.id
  depends_on = [aws_s3_bucket_versioning.lab]

  rule {
    id     = "clean-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
    expiration {
      expired_object_delete_marker = true
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "deny_insecure_transport" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.lab.arn, "${aws_s3_bucket.lab.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "lab" {
  bucket = aws_s3_bucket.lab.id
  policy = data.aws_iam_policy_document.deny_insecure_transport.json
}
```

## 5. Security Best Practices (DevSecOps lens)
- [x] Least privilege applied? Custom policy scoped to lab-prefix buckets instead of `AmazonS3FullAccess`, plus a guardrail Deny on Block Public Access changes (it fired as designed). Gap: `s3:*` on those buckets is broader than a real workload needs.
- [x] Encryption at rest / in transit? At rest: SSE-S3 default observed. In transit: bucket policy denying `aws:SecureTransport = false` (plain HTTP refused). Gap: SSE-KMS and the extra `kms:Decrypt` permission are not covered yet (Phase 4, KMS).
- [ ] Logging & monitoring enabled? Not enabled in this lab. Next: S3 server access logs or CloudTrail data events.
- [x] Public exposure reviewed? All four Block Public Access settings `true`, ACLs disabled (`BucketOwnerEnforced`), anonymous requests return 403.
- Versioning protects against overwrite and delete. Not covered: MFA Delete, Object Lock.
- A pre-signed URL is a bearer token: anyone holding it can use it until it expires. Keep the expiry short and never put URLs in logs or tickets. It also exposes the signer's access key ID in `X-Amz-Credential`.
- A deleted bucket's name becomes available to anyone. Anything still referencing the old name can be hijacked, like a dangling DNS record (see the Route 53 subdomain takeover note).
- Redact the account ID (the bucket name includes it), access key IDs and request IDs before committing.

## 6. Errors I Hit & How I Debugged Them

| Error / Symptom | Root Cause | Fix | Notes |
|---|---|---|---|
| `AccessDenied` on `s3 mb` as the CLI user | Implicit deny: no identity-based policy allowed `s3:CreateBucket` | Created `s3-learning-lab-policy` scoped to lab buckets and attached it | Don't reach for `AmazonS3FullAccess` |
| Anonymous `curl` returns 403 for both an existing and a missing key | Without `s3:ListBucket`, S3 won't reveal whether a key exists | Expected behavior | With ListBucket rights, a missing key returns **404** instead, a useful debugging signal |
| `put-public-access-block` returns `explicit deny in an identity-based policy: ...s3-learning-lab-policy` | My guardrail Deny, on purpose | None needed. The message names the policy to edit | An explicit Deny beats any Allow |
| `s3 ls` over HTTP returns `explicit deny in a resource-based policy` | The bucket policy denies non-TLS requests, on purpose | Use HTTPS | The wording tells me the bucket policy, not IAM, is the problem |
| AWS CLI output stuck on a `:` prompt | The CLI pager (`less`) was holding long output | Press `q`; `export AWS_PAGER=""` | |
| Pre-signed test returned `AccessDenied` | I curled the plain object URL (no signature) and the 60s link had already expired | Captured the URL in a variable, quoted it, and tested before and after expiry | Unquoted `&` in the URL also breaks the shell. Expiry gives `Request has expired` |

## 7. Cost Gotchas
- Old versions and delete markers keep billing after a "delete". A versioned bucket needs a lifecycle rule or an explicit cleanup.
- Incomplete multipart uploads are invisible in the console but billed. Use `AbortIncompleteMultipartUpload`.
- Lifecycle transitions to Standard-IA need at least 30 days, and by default objects under 128 KB are not moved (observed `all_storage_classes_128K`).
- Requests and data transfer out are billed separately from storage.
- `aws s3 rb --force` does not remove versions. Empty the bucket in the console first.
- The lab itself cost effectively nothing: a few bytes and a handful of requests.

## 8. CLI Cheat Sheet
```bash
aws s3 ls
aws s3 mb s3://<bucket> --region us-east-2
aws s3 cp <file> s3://<bucket>/<key>
aws s3 rm s3://<bucket>/<key>
aws s3 presign s3://<bucket>/<key> --expires-in 60
aws s3api get-public-access-block --bucket <bucket>
aws s3api put-bucket-versioning --bucket <bucket> --versioning-configuration Status=Enabled
aws s3api list-object-versions --bucket <bucket>
aws s3api delete-object --bucket <bucket> --key <key> --version-id <id>
aws s3api get-bucket-lifecycle-configuration --bucket <bucket>
aws s3api get-bucket-policy --bucket <bucket>
export AWS_PAGER=""
```

## 9. Further Reading
- [Amazon S3 User Guide](https://docs.aws.amazon.com/AmazonS3/latest/userguide/)
- [How Amazon S3 authorizes a request](https://docs.aws.amazon.com/AmazonS3/latest/userguide/how-s3-evaluates-access-control.html)
- [Blocking public access to S3 storage](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html)
- [Using versioning in S3 buckets](https://docs.aws.amazon.com/AmazonS3/latest/userguide/Versioning.html)
- [Managing the lifecycle of objects](https://docs.aws.amazon.com/AmazonS3/latest/userguide/object-lifecycle-mgmt.html)
- [Sharing objects with presigned URLs](https://docs.aws.amazon.com/AmazonS3/latest/userguide/ShareObjectPreSignedURL.html)