# AWS Secrets Manager

> Phase 4: Security | Region: `us-east-2` | Done through the AWS Console

## What it is

AWS Secrets Manager stores, encrypts, controls access to and (optionally) rotates secrets such as database passwords and API keys. Applications fetch the secret at runtime through an API call, so nothing sensitive lives in code, config files or environment variables.

## Why it matters (DevSecOps)

- Removes hard-coded credentials from code and pipelines
- Access is controlled by IAM and by resource policies, and every read is logged in CloudTrail
- Encryption uses KMS, so access can be cut off by disabling the key
- Rotation shortens the life of any leaked password

## Lab architecture

| Piece | Purpose |
|---|---|
| KMS CMK `learning-secrets-key` | Encrypts the secrets (instead of the default `aws/secretsmanager` key) |
| Secret `learning/app-db-credentials` | JSON with `username` and `password` (fake lab values) |
| Secret `learning/other-secret` | A second secret used for the negative test |
| IAM role `ec2-secrets-reader-role` | Inline policy allowing `secretsmanager:GetSecretValue` on one secret only |
| EC2 `secrets-test` (default VPC) | Reads the secret using the role, with no stored credentials |
| Secret resource policy | Explicit deny for everyone except the role and `aayush-admin` |

## Steps performed

1. **Created a customer-managed KMS key** (`learning-secrets-key`), with `aayush-admin` as administrator and user.
2. **Stored a secret** (`learning/app-db-credentials`) of type "Other type of secret", encrypted with the CMK.
3. **Created an IAM role for EC2** with an inline policy scoped to the secret ARN with a trailing `-*`, because Secrets Manager appends a random 6-character suffix to every secret ARN:
   ```json
   {
     "Version": "2012-10-17",
     "Statement": [{
       "Effect": "Allow",
       "Action": "secretsmanager:GetSecretValue",
       "Resource": "arn:aws:secretsmanager:us-east-2:<ACCOUNT_ID>:secret:learning/app-db-credentials-*"
     }]
   }
   ```
4. **Launched an EC2 instance** in the default VPC (every subnet there is public; auto-assign public IP on) with the role attached as an instance profile and a dedicated security group allowing SSH from my IP only.
5. **Read the secret from the instance with no credentials:**
   ```bash
   aws sts get-caller-identity          # shows assumed-role/ec2-secrets-reader-role
   ls ~/.aws                            # only the "cli" cache folder, no credentials file
   aws secretsmanager get-secret-value \
     --secret-id learning/app-db-credentials --region us-east-2 \
     --query SecretString --output text
   # {"username":"appuser","password":"<LAB_PASSWORD>"}
   ```
6. **Least-privilege negative test:** the same role tried to read `learning/other-secret`:
   ```
   AccessDeniedException: User: arn:aws:sts::<ACCOUNT_ID>:assumed-role/ec2-secrets-reader-role/<INSTANCE_ID>
is not authorized to perform: secretsmanager:GetSecretValue on resource: learning/other-secret
because no identity-based policy allows the secretsmanager:GetSecretValue action
   ```

The allowed secret still worked from the same instance.
7. **Resource policy:** added a policy on the secret that denies `GetSecretValue` to every principal except the EC2 role and `aayush-admin` (using `StringNotLike` on `aws:PrincipalArn`). From the Mac as `aayush-cli`:
    ```
    user/aayush-cli is not authorized to perform: secretsmanager:GetSecretValue on resource:
learning/app-db-credentials with an explicit deny in a resource-based policy
    ```
The role (on EC2) and `aayush-admin` (in CloudShell) still read the secret.
8. **Versions and rotation:** changed the password by hand and inspected the version labels with `aws secretsmanager list-secret-version-ids`. The new version became `AWSCURRENT` and the old one `AWSPREVIOUS`. Read each with `--version-stage`. Opened the rotation settings without enabling them.
9. **CloudTrail:** in Event history, filtered on `GetSecretValue`. Saw the successful calls from the role and the `AccessDenied` events from the denied attempts. The secret value itself never appears in the log, only the call metadata.

## Key concepts

### Implicit deny vs explicit deny

| Message | Meaning |
|---|---|
| "no identity-based policy allows the action" | **Implicit deny.** Nothing granted access. |
| "explicit deny in a resource-based policy" | **Explicit deny.** Something actively forbids it, and an explicit deny always beats any allow. |

An explicit deny in a resource policy is evaluated first, so even a principal with no Secrets Manager permissions of its own shows the *explicit* message.

### Why `-*` on the secret ARN
Secret ARNs end in a random suffix, so an IAM policy that names a secret must wildcard it.

### Secrets Manager and KMS
The caller needs both `secretsmanager:GetSecretValue` and permission to use the KMS key (key policy or grant). A role missing the KMS permission gets an `AccessDeniedException` mentioning `kms:Decrypt`.

### Version labels
- `AWSCURRENT`: what applications get by default
- `AWSPREVIOUS`: the prior value
- `AWSPENDING`: used only while a rotation is in progress

### Rotation
Rotation automatically changes the secret on a schedule (for example every 30 days), and the secret and the real system (such as a database) must change together. A Lambda does it in four steps: `createSecret`, `setSecret`, `testSecret`, `finishSecret`. For RDS, Redshift and DocumentDB, AWS provides ready-made Lambdas. For an "Other type of secret" you must write your own. Applications keep working during rotation because they always fetch `AWSCURRENT`.

## Debugging notes

- **CloudShell runs as the console identity** (here `aayush-admin`), so testing as `aayush-cli` has to be done from the local terminal, with `--region us-east-2` because that user's default region is different.
- **The launch wizard does not label subnets "public" or "private".** In the default VPC every subnet has a route to the internet gateway.
- **EC2 Instance Connect connects from AWS's IP range**, not from my IP, so an SSH rule restricted to "My IP" blocks it.
- **My first prediction was wrong:** I expected the resource policy test to give an implicit deny until I attached extra permissions, but the resource policy's deny matched immediately, giving the explicit message.

## Security notes

- Never put a real secret in a lab. These values were fake.
- A deny in a resource policy can lock out administrators. Always keep an exception for an admin principal.
- Prefer a CMK when you need auditability and the ability to revoke access to all secrets under a key.
- Scope each role to the specific secret ARN, never `Resource: "*"`.

## Cost

About $0.40 per secret per month, prorated by day, plus a small charge per 10,000 API calls. KMS adds $1 per key per month, prorated. A one-day lab cost a few rupees.

## Cleanup performed

1. Terminated the EC2 instance
2. Scheduled both secrets for deletion (7-day recovery window)
3. Deleted the IAM role and its instance profile; confirmed no stray policies remained on `aayush-cli`
4. Deleted the lab security group
5. Scheduled the CMK for deletion (7-day window, status Pending deletion)
6. Verified with `list-secrets --include-planned-deletion`, `describe-instances` and `describe-key`

## Interview questions this covers

- Secrets Manager vs SSM Parameter Store?
- What is the difference between an implicit and an explicit deny?
- How does an EC2 instance read a secret without credentials?
- What are `AWSCURRENT`, `AWSPREVIOUS` and `AWSPENDING`?
- How does rotation work, and why can't a generic secret rotate automatically?
- Why must a role have KMS permissions as well as Secrets Manager permissions?

## References

- AWS Secrets Manager User Guide
- AWS KMS Developer Guide