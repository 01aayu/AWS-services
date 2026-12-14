# AWS KMS (Key Management Service)

## What it is
AWS KMS creates and manages encryption keys and performs cryptographic operations with them. Key material never leaves KMS in plaintext. Other services (S3, EBS, RDS, Secrets Manager) call KMS to protect their data.

## Why it matters for DevSecOps
- Central control over who can use a key, separate from who can administer it
- Every key use is logged in CloudTrail, which gives an audit trail
- Disabling or deleting a key revokes access to the data it protects (crypto-shredding)

## Key concepts
| Concept | Meaning |
|---|---|
| AWS managed key | Created and managed by AWS for a service; you cannot change its policy |
| Customer managed key (CMK) | Created by you; you control the key policy, rotation and lifecycle |
| Key policy | The primary resource policy on a KMS key; IAM policies only apply if the key policy allows it (the root-account statement) |
| Key administrator vs key user | Administrators manage the key; users can use it for encrypt/decrypt |
| Envelope encryption | KMS protects a data key, and the data key encrypts the actual data |
| Bucket Key | S3 caches a bucket-level key to reduce KMS calls and cost |
| Key rotation | New key material each year; key ID and ARN stay the same, old material is kept for decrypting old data |

## Lab environment
- Region: `us-east-2`
- Identity: `aayush-admin` (Console)
- Key: symmetric customer managed key, alias `learning-kms-key`
- Bucket: `aayush-learning-s3-kms-<suffix>`

## Lab steps
1. **Create the key**: symmetric, encrypt and decrypt, alias `learning-kms-key`. Added `aayush-admin` as key administrator and key user. Read the key policy and found the root-account statement that lets IAM policies control the key.
2. **Create an S3 bucket** with default encryption set to SSE-KMS using the CMK, Block Public Access left on, Bucket Key left enabled.
3. **Upload and read an object**. The object properties show SSE-KMS and the key ARN. Opening the object works as admin.
4. **Enable automatic rotation** on the key (365 days by default).
5. **Disable the key** and try to read the object again.
6. **Review CloudTrail** (event source `kms.amazonaws.com`) for the KMS events caused by the upload, read and disable actions.
7. **Cleanup**: emptied and deleted the bucket, removed the alias, then scheduled key deletion with the minimum 7-day waiting period. The key shows `Pending deletion`.

## What I observed
- With the key disabled, the object stayed readable for a while, then reads failed with `AccessDenied`. S3 reports the underlying KMS failure as an access error.
- The delay is most likely the Bucket Key cache: S3 calls KMS less often, so a revoked key does not take effect immediately.
- The disable action and the KMS calls from S3 appear in CloudTrail event history.

## Debugging notes
| Symptom | Cause | Fix |
|---|---|---|
| Object still readable right after disabling the key | Bucket Key caching, or the key/page state not refreshed | Confirm the key status is `Disabled`, reopen from a fresh tab, wait a few minutes; for an immediate effect, disable Bucket Key for new uploads |
| Object appeared empty | Local file was empty at upload time | Recreate the file, check it with `cat`, re-upload |

## Security takeaways
- The key policy is the root of trust; IAM permissions alone cannot grant access to a CMK
- Separate key administrators from key users (least privilege)
- Bucket Key reduces KMS cost but delays how fast key revocation takes effect
- Disabling a key is reversible; scheduled deletion is not once the waiting period ends
- CloudTrail records the key-management and data-key events for auditing

## Cost
- A customer managed key has a monthly charge while it is active, plus a charge per API request
- A key in `Pending deletion` state is not billed

## Cleanup
- [x] S3 bucket emptied and deleted
- [x] Alias deleted
- [x] Key scheduled for deletion (7-day minimum waiting period)
- [x] Key state verified as `Pending deletion`

## Key learnings
1. A KMS key cannot be deleted immediately: the minimum waiting period is 7 days
2. Disable the key first, then schedule deletion, after removing everything that depends on it
3. Revoking a key is a real access control, but caching layers can delay the effect