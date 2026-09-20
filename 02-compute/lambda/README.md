# Lambda

**Phase:** 02 - Compute
**Status:** ✅ Completed

---

## 1. What it is & when to use it
Lambda is AWS's serverless compute service — a fundamental shift from every other compute service covered so far. EC2 (even behind an ALB) is an **always-on server**, running and costing money whether or not it's handling traffic. Lambda flips this: you upload code, AWS runs it only when triggered, and billing is based only on the milliseconds the code actually executes. No server to patch, no OS to manage, no idle cost. This matters for DevSecOps because it removes an entire category of infrastructure to secure and maintain — but introduces its own concerns (execution role scope, cold starts, timeout/memory tuning).

## 2. Core Concepts

```

Trigger (API call, S3 upload, schedule, SQS message, etc.)
│
▼
[Lambda Function] ← AWS provisions a container behind the scenes, runs the code, tears it down
│
▼
Response / Action
│
(function disappears until the next trigger — no persistent server)

```


- **Function** — the code (Python, Node.js, Java, etc.) plus a handler (entry point AWS calls on invocation).
- **Trigger** — what invokes the function: API Gateway request, S3 upload, CloudWatch schedule (cron), SQS message, etc.
- **Execution role** — the same IAM Role pattern seen in the EC2 module, applied to Lambda: the function needs an IAM Role (not a user, not access keys) to access other AWS services. Choosing "Create a new role with basic Lambda permissions" at function creation auto-generates a role scoped to exactly one permission — writing logs to CloudWatch — nothing more. This is least privilege by default, not something that had to be manually configured.
- **Cold start vs warm start** — the first invocation after idle time requires AWS to provision a fresh execution environment (`INIT_START` in the logs, with a separate `Init Duration`). Subsequent invocations within a short window reuse that same container ("warm") with no initialization overhead. Confirmed hands-on (see lab) — this is not guaranteed/deterministic behavior, it's an AWS optimization, so identical-looking test clicks can still occasionally trigger a fresh cold start.
- **Billed Duration vs Duration** — `Duration` is the actual code execution time; `Billed Duration` is what's actually charged, rounded up and inclusive of cold-start initialization overhead when one occurs. A function with frequent cold starts can be billed meaningfully more than its raw code execution time would suggest.
- **Stateless** — each invocation is independent; nothing persists between calls unless explicitly stored elsewhere (S3, DynamoDB, etc.).

## 3. Hands-on Lab
### Console steps
1. Created function `learning-lambda`, runtime Python 3.12, using the default "Create a new role with basic Lambda permissions" execution role option
2. Replaced the default code with a simple handler that logs the incoming event and returns a JSON response
3. Deployed, then ran a test invocation via the console's Test feature
4. Confirmed execution succeeded, response returned correctly, and logs appeared in both the console's inline log viewer and CloudWatch Logs — proving the auto-generated execution role has exactly enough permission (log-writing) and nothing more
5. Ran Test again shortly after — still showed a cold start (`Init Duration` present) — noted this didn't match the expected "should be warm now" assumption, and reasoned through why (console Test invocations don't guarantee the same container-reuse behavior as tightly-spaced production triggers; warm reuse is a best-effort optimization, not a guarantee)
6. Ran Test twice in rapid succession — the second invocation showed **no `Init Duration` at all**, confirming a genuine warm start, with Billed Duration dropping from ~85ms to 15ms, closely matching the actual Duration

### Code
```python
import json

def lambda_handler(event, context):
    print("Lambda invoked with event:", json.dumps(event))
    return {
        'statusCode': 200,
        'body': json.dumps('Hello from Lambda — DevSecOps learning lab')
    }
```

### Observed cold vs warm comparison
| | Cold start | Warm start |
|---|---|---|
| Init Duration | ~80ms (extra) | none (absent from log entirely) |
| Duration (actual code) | ~2ms | ~14ms |
| Billed Duration | ~85ms | 15ms |

## 4. Infrastructure as Code
```hcl
# Reference only — not yet applied
resource "aws_iam_role" "lambda_exec" {
  name = "learning-lambda-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_lambda_function" "learning_lambda" {
  function_name = "learning-lambda"
  runtime       = "python3.12"
  handler       = "lambda_function.lambda_handler"
  role          = aws_iam_role.lambda_exec.arn
  filename      = "function.zip"
}
```

## 5. Security Best Practices (DevSecOps lens)
- [x] Used the auto-generated least-privilege execution role rather than attaching a broad policy — confirmed via CloudWatch that only logging permission was needed and granted
- [x] Verified logs are actually reaching CloudWatch as expected, not just assumed
- [ ] Not yet explored: adding a real trigger (API Gateway) and testing what additional execution role permissions that requires
- [ ] Not yet explored: timeout/memory tuning, environment variables, or secrets injection via Secrets Manager (later phase)
- [ ] VPC-attached Lambda (for reaching private resources like RDS) not yet covered

## 6. Errors I Hit & How I Debugged Them
| Error / Symptom | Root Cause | Fix | Notes |
|---|---|---|---|
| Expected the second Test click to show a warm start (no Init Duration), but it still showed one | Cold-vs-warm container reuse is a best-effort AWS optimization, not a deterministic guarantee — console Test invocations in particular don't reliably reuse containers the way tightly-spaced real triggers might | Not a bug — re-ran Test in rapid succession (back-to-back within seconds) and confirmed a genuine warm start that time, with Init Duration absent entirely | Good example of expected behavior not matching a textbook assumption on the first try — worth verifying real system behavior directly rather than assuming a single test proves a rule |

## 7. Cost Gotchas
- Lambda's free tier is generous (1M free requests/month, 400,000 GB-seconds of compute) — this lab's usage is negligible.
- Billed Duration includes cold-start overhead, not just raw code execution — a function invoked infrequently (always cold) can cost more per-invocation than one invoked frequently (mostly warm).
- No idle cost at all — unlike EC2, a Lambda function sitting completely unused costs $0, which is the core value proposition of serverless for spiky/infrequent workloads.

## 8. CLI Cheat Sheet
```bash
# Invoke a function from the CLI
aws lambda invoke --function-name learning-lambda --payload '{}' response.json

# List functions
aws lambda list-functions

# View a function's execution role
aws lambda get-function --function-name learning-lambda --query 'Configuration.Role'

# Tail logs live
aws logs tail /aws/lambda/learning-lambda --follow
```

## 9. Further Reading
- [AWS Lambda Docs](https://docs.aws.amazon.com/lambda/)
- [Lambda Execution Role Docs](https://docs.aws.amazon.com/lambda/latest/dg/lambda-intro-execution-role.html)
- [Understanding Lambda Cold Starts](https://docs.aws.amazon.com/lambda/latest/operatorguide/execution-environments.html)