# CloudFormation

Infrastructure as Code on AWS: declare resources in a template, deploy them as a stack, preview changes before applying them, and detect manual changes.

## What I built

A secure S3 bucket defined in a YAML template and deployed as the stack `learning-cfn-bucket` in `us-east-2`, done through the console as `aayush-admin`.

## Template

```yaml
AWSTemplateFormatVersion: "2010-09-09"
Description: Phase 5 lab - secure S3 bucket
Parameters:
  Env:
    Type: String
    Default: dev
    AllowedValues: [dev, prod]
Resources:
  LabBucket:
    Type: AWS::S3::Bucket
    Properties:
      BucketName: !Sub "aayush-learning-s3-cfn-${Env}-${AWS::AccountId}"
      VersioningConfiguration:
        Status: Enabled
      BucketEncryption:
        ServerSideEncryptionConfiguration:
          - ServerSideEncryptionByDefault:
              SSEAlgorithm: AES256
      PublicAccessBlockConfiguration:
        BlockPublicAcls: true
        BlockPublicPolicy: true
        IgnorePublicAcls: true
        RestrictPublicBuckets: true
      LifecycleConfiguration:
        Rules:
          - Id: expire-old-versions
            Status: Enabled
            NoncurrentVersionExpiration:
              NoncurrentDays: 30
      Tags:
        - Key: Env
          Value: !Ref Env
Outputs:
  BucketName:
    Value: !Ref LabBucket
  BucketArn:
    Value: !GetAtt LabBucket.Arn
```

## Concepts

- **Template**: the declared desired state. **Stack**: one deployed instance of a template.
- **Parameters** make a template reusable. **Intrinsic functions** (`!Ref`, `!Sub`, `!GetAtt`) resolve values at deploy time.
- **Outputs** expose values to you or to other stacks.
- **Change set**: a preview of what an update will do before anything is applied.
- **Drift detection**: compares the live resources with the template.
- **Rollback**: a failed create or update restores the last working state automatically.

## Lab steps and results

1. **Create stack**: uploaded the template, chose `Env=dev`, and got `CREATE_COMPLETE`. The Outputs tab showed the bucket name and ARN.
2. **Change set that replaces (previewed, not executed)**: changing `Env` from `dev` to `prod` showed `Replacement: True`. The bucket name depends on `Env` and S3 names can't be renamed, so CloudFormation would delete and recreate the bucket. On a bucket with data that would be destructive, and the preview made it visible before any change was made.
3. **Change set that updates in place (executed)**: added a lifecycle rule to the template. The change set showed `Replacement: False`, and after executing it the stack reached `UPDATE_COMPLETE` and the rule `expire-old-versions` appeared in S3 under Management.
4. **Drift detection**: suspended versioning by hand in S3. Detect drift reported the stack as `DRIFTED`, with `VersioningConfiguration.Status` expected `Enabled` and actual `Suspended`. After re-enabling versioning, drift detection returned `IN_SYNC`.
5. **Failed update and rollback**: added a second bucket with the same name as the existing one. Creation failed with an "already exists" error, and the stack went through `UPDATE_ROLLBACK_IN_PROGRESS` to `UPDATE_ROLLBACK_COMPLETE`, with the original bucket and its lifecycle rule untouched.

## Security takeaways

- Read the **Replacement** column in every change set before executing. A small parameter edit can mean delete and recreate.
- Drift detection catches manual changes made outside the template, such as someone disabling versioning or loosening public access settings.
- A rolled-back stack is not left half-built, so a failed deploy does not leave unmanaged resources behind.
- `validate-template` only checks syntax, not whether property values are sensible. Policy and security checks come from scanning tools (covered later in this phase).
- Account IDs show up in bucket names and ARNs. Redact them before committing.

## Cleanup

Deleted the stack `learning-cfn-bucket`, which removed the bucket. The bucket was empty, so the delete succeeded. A versioned bucket that still holds objects makes the stack delete fail until the bucket is emptied. Verified in S3 that the bucket is gone.

## Cost

Effectively zero. CloudFormation has no charge for stacks of native AWS resources, and the bucket held no data.