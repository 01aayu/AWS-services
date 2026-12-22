# Terraform

Infrastructure as Code: provision, change and destroy AWS resources from `.tf` files.

## Core concepts

| Concept | Meaning |
|---|---|
| Provider | Plugin that talks to an API (here `hashicorp/aws`) |
| Resource | Something Terraform creates and manages |
| Data source | Something Terraform only reads |
| State | Terraform's record mapping code to real resources |
| Plan | Preview of changes; modifies no infrastructure |
| Backend | Where state is stored |

Plan symbols: `+` create, `~` update in place, `-` destroy, `-/+` replace.

## Lab

**Built in `us-east-2`:** an S3 bucket, a security group in the default VPC, and one ingress rule (TCP 443 from the VPC CIDR). The default VPC was read through a data source.

Code: [`lab/main.tf`](lab/main.tf)

### Workflow

```bash
terraform init
terraform fmt
terraform validate
terraform plan
terraform apply
terraform state list
terraform destroy
```

### 1. Drift detection

Changed the ingress rule port from 443 to 8443 in the console. `terraform plan` showed:

```
~ from_port = 8443 -> 443
~ to_port   = 8443 -> 443
```

`terraform apply` reverts manual changes to match the code.

### 2. Remote state with S3 native locking

The state bucket was created with the AWS CLI, outside this configuration, with versioning enabled.

```hcl
backend "s3" {
  bucket       = "<STATE_BUCKET>"
  key          = "tf-lab/terraform.tfstate"
  region       = "us-east-2"
  encrypt      = true
  use_lockfile = true
}
```

```bash
terraform init -migrate-state
```

No DynamoDB table is needed for locking.

### 3. State locking

Held an `apply` at the confirmation prompt and ran `plan` from a second terminal:

```
Error: Error acquiring the state lock
api error PreconditionFailed (HTTP 412)
```

The `.tflock` object is written only if it does not already exist, so the second run is rejected.

## Errors hit

| Error | Cause | Fix |
|---|---|---|
| `UnauthorizedOperation: ec2:ModifySecurityGroupRules` on apply (`plan` had worked) | IAM policy had Authorize/Revoke but not Modify | Added the action |
| `Unexpected "backend" block` | `backend` nested inside `required_providers` | Moved it directly under `terraform` |

## Security notes

- State can contain secrets in plain text: never commit it; encrypt and restrict the state bucket.
- Commit `.terraform.lock.hcl` to pin provider versions.
- A clean `plan` does not prove the identity has permission to `apply`.
- Drift detection covers only resources Terraform tracks; a manually added rule may go unnoticed.

## Cleanup

1. `terraform destroy`
2. Empty (all versions) and delete the state bucket
3. Remove the temporary IAM policy