# AWS WAF and Shield

## What they are

- **AWS WAF** is a layer 7 web application firewall. It inspects HTTP requests and allows, blocks, counts or challenges them using rules. It attaches to an ALB, CloudFront, API Gateway or AppSync.
- **AWS Shield** protects against DDoS attacks. **Standard** is automatic and free on all resources. **Advanced** is a paid subscription with a large monthly commitment (read about only, not enabled).

## Why it matters (DevSecOps view)

- Security groups and NACLs decide who can connect and on which port. WAF decides what the request contains. They protect different layers.
- WAF is opt-in: nothing is inspected until a web ACL is created and associated with a resource.
- Count mode lets you roll out rules safely and check for false positives before blocking.

## Lab environment

- Region: `us-east-2`
- Identity: `aayush-admin` (console)
- Target: an internet-facing ALB in the default VPC with a fixed-response default action (HTTP 200), so no backend was needed. The security group allowed port 80 from my IP only.

## What I built

1. ALB with a fixed 200 response and a security group allowing HTTP from my IP.
2. Confirmed a plain curl returned 200 before any web ACL existed (WAF is not on by default).
3. Created a regional web ACL using "Build your own pack" in the new protection pack UI, with:
   - the AWS managed **Core rule set**
   - a custom **rate-based rule** (aggregated by source IP, lowest limit the console allowed)
4. Started both rules in Count mode, then moved to Block.

## Results

| Test | Mode | Result |
|------|------|--------|
| XSS payload in the query string | Count | 200 OK, matched `CrossSiteScripting_QUERYARGUMENTS`, recorded in the counts |
| Same request | Block | 403 Forbidden, returned before the ALB listener rule ran |
| Request loop from one IP (rate rule in Block) | Block | 403 started after 43 requests |

## Key learnings

- WAF does nothing until a web ACL is attached. A 200 from an ALB only proves the security group and listener rule allowed it.
- Count mode records matches and still allows the request, so it is the safe first stage.
- A group-level Count override affects all rules in a group. Removing it lets each rule use its own action.
- Rule names matter: `CrossSiteScripting_QUERYARGUMENTS` matched a payload in the query string, while the URI-path XSS rule only inspects the path.
- Rate-based rules are not instant. WAF evaluates counts every few seconds, so a burst can exceed the limit before blocking begins (43 requests here).
- The protection pack bundles carry paid rule groups (bot control, DDoS and others). Building your own pack kept the lab to the Core rule set and one custom rule.
- A blocked request is rejected by WAF before it reaches the listener rules or any backend.

## Skipped / not covered

- WAF logging to CloudWatch Logs or S3
- SQL injection and other managed groups
- IP allow/block lists and geographic restriction
- Shield Advanced (read about only)
- CloudFront-scoped web ACLs

## Cleanup

- Disassociated and deleted the web ACL.
- Deleted the ALB and its security group.
- Verified no web ACLs or load balancers remained in the region.

## Cost

WAF is not free tier: web ACLs and rules bill per hour plus per request. The lab ran for a few hours with one rule group and one custom rule, so the cost was small, but only because everything was deleted afterwards.