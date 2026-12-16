# Amazon GuardDuty

> Phase 4: Security | Region: `us-east-2` | Done through the AWS Console

## What it is

Amazon GuardDuty is a managed threat detection service. It continuously analyzes CloudTrail events, VPC Flow Logs and DNS query logs (plus optional sources such as S3, EKS, Lambda, RDS and malware scanning) and raises **findings** when activity looks malicious or unauthorized. There are no agents to install and no changes to workloads, and it reads logs AWS already collects.

## Why it matters (DevSecOps)

- Detective control: KMS and Secrets Manager protect data and credentials, and GuardDuty tells you when something looks wrong anyway
- Detects compromised instances, stolen credentials, crypto-mining, reconnaissance and communication with known-bad domains
- Findings flow to EventBridge, so detection can drive alerting and automated response

## Lab architecture

| Piece | Purpose |
|---|---|
| GuardDuty detector (`us-east-2`) | Foundational plan, 30-day free trial |
| EC2 `guardduty-test` (default VPC, no IAM role) | Source of the test DNS lookup |
| EventBridge rule `guardduty-high-severity` (default bus) | Matches findings with severity >= 4 |
| SNS topic `guardduty-alerts` + email subscription | Delivers the alert |

## Steps performed

1. **Enabled GuardDuty** in the console and accepted the free trial. Nothing was installed anywhere.
2. **Generated sample findings** (**Settings** → **Generate sample findings**). Read several finding types (EC2, IAM user, S3) and their severity, resource, actor and action fields. Sample findings carry a `[SAMPLE]` prefix.
3. **Triggered one real finding.** Launched a `t3.micro` in the default VPC and ran a lookup of GuardDuty's published test domain:
   ```bash
   dig guarddutyc2activityb.com any
   ```
   The answer was an SOA record from the registrar, which doesn't matter, since the query itself is the event. The `SERVER:` line showed `172.31.0.2`, the VPC's built-in Route 53 Resolver, which is the path GuardDuty monitors.
4. **The finding appeared after about 25 minutes**: the instance queried a known command-and-control server domain (type `Backdoor:EC2/C&CActivity.B!DNS`, resource `<INSTANCE_ID>`).
5. **Built the alert path:** SNS topic and confirmed email subscription → EventBridge rule on the **default** bus with this pattern:
   ```json
   {
     "source": ["aws.guardduty"],
     "detail-type": ["GuardDuty Finding"],
     "detail": { "severity": [{ "numeric": [">=", 4] }] }
   }
   ```
   with the SNS topic as the target.
6. **Tested the alert path** by regenerating sample findings. 18 emails arrived, one per sample finding at severity 4 or above.
7. **Noise control:** looked at suppression rules, archiving, and the Trusted IP list and Threat IP list.
8. **Cleanup** (below).

## Key concepts

### Finding type naming
`ThreatPurpose:ResourceType/ThreatFamilyName.Variant!DetectionMechanism`

For `Backdoor:EC2/C&CActivity.B!DNS`: purpose *Backdoor*, resource *EC2*, family *C&CActivity* (command and control), detected through *DNS* logs. A command-and-control lookup is among the earliest signs that a machine is compromised, because malware calls home for instructions.

### Where the data comes from
GuardDuty reads the VPC's Route 53 Resolver logs itself. A host that uses an external resolver (for example `8.8.8.8`) does not generate that data, and its lookups would not be seen.

### Severity
Findings carry a numeric severity (Low, Medium, High). The EventBridge rule uses `>= 4` to cover Medium and High.

### Findings are not instant
A real finding took about 25 minutes. GuardDuty is for detection, not for real-time blocking.

### Suppress, archive, trusted lists
- **Archive** hides a finding but keeps it.
- **Suppression rules** archive future matches automatically, for known-harmless noise.
- **Trusted IP list** (known good) and **Threat IP list** (known bad) are loaded from files in S3.

## Debugging notes

- **Browser or SSH connection hung after launch.** With 3/3 status checks passing, the cause was the network path: an SSH rule limited to "My IP" goes stale when the client's IP changes, and EC2 Instance Connect connects from AWS's own IP range, not from the user's.
- **EventBridge console has no top-level "Rules" page.** Rules live under **Buses** → **default** → **Rules**. "Create event bus" makes a custom bus, and GuardDuty publishes only to the default bus.
- **No alert emails at first.** The SNS topic's default access policy allows only principals from the same account (`AWS:SourceOwner`). EventBridge publishes as the service principal `events.amazonaws.com`, so every delivery was refused. The fix was adding a statement for that principal:
  ```json
  {
    "Sid": "AllowEventBridgePublish",
    "Effect": "Allow",
    "Principal": { "Service": "events.amazonaws.com" },
    "Action": "sns:Publish",
    "Resource": "arn:aws:sns:us-east-2:<ACCOUNT_ID>:guardduty-alerts"
  }
  ```
  After the fix, sample findings produced emails.
- **A rule only catches events created after it exists.** A finding generated before the rule was created is not replayed, so regenerating sample findings is the quick way to test.

## Security notes

- Tighten the SNS statement for production with a condition so only this rule can publish:
  ```json
  "Condition": { "ArnEquals": { "aws:SourceArn": "arn:aws:events:us-east-2:<ACCOUNT_ID>:rule/guardduty-high-severity" } }
  ```
- Disabling GuardDuty deletes its findings, so export or screenshot anything you need first.
- Never put real account IDs, instance IDs or topic ARNs in a public repo.

## What a real response would look like

1. Isolate the instance (replace its security group with one that has no rules)
2. Snapshot its EBS volumes for forensics before changing anything
3. Review CloudTrail and VPC Flow Logs for what else it contacted
4. Rotate any credentials it could reach (its role, secrets and keys)
5. Rebuild from a known-good image instead of cleaning the instance

## Cost

30-day free trial per account and region. After the trial, billing depends on the volume of logs analyzed. The lab itself cost nothing beyond a few hours of a `t3.micro`.

## Cleanup performed

1. Terminated the EC2 instance and deleted its security group
2. Deleted the EventBridge rule
3. Deleted the SNS subscription and topic
4. Disabled GuardDuty (this deletes the findings, which were saved first)
5. Verified:
   ```bash
   aws guardduty list-detectors --region us-east-2        # "DetectorIds": []
   aws ec2 describe-instances --region us-east-2 \
     --filters Name=instance-state-name,Values=running,pending,stopped \
     --query 'Reservations[].Instances[].InstanceId'      # []
   ```

## Interview questions this covers

- What data sources does GuardDuty analyze, and does it need agents?
- How do you read a finding type like `Backdoor:EC2/C&CActivity.B!DNS`?
- How do GuardDuty findings reach an email or a ticket system?
- Why can an SNS topic ignore messages from EventBridge, and how do you fix it?
- What would you do if GuardDuty reported a compromised instance?
- What is the difference between archiving and suppressing a finding?

## References

- Amazon GuardDuty User Guide
- Amazon EventBridge User Guide
- Amazon SNS Developer Guide