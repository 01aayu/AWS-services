# ECS & Fargate

**Phase:** 02 - Compute
**Status:** ✅ Completed

---

## 1. What it is & when to use it
ECS (Elastic Container Service) is AWS's own container orchestrator: it runs Docker containers without Kubernetes. Fargate is its serverless compute mode. Instead of provisioning and patching EC2 instances to host containers, you hand AWS a container image plus CPU/memory, and AWS runs it with no servers to manage. It is the same idea as Lambda, applied to long-running containers. Use it when you want containers in production without operating a cluster of nodes. The trade-off is that ECS is AWS-proprietary, so it is less portable than Kubernetes/EKS.

## 2. Core Concepts
```

Task Definition (blueprint: image, CPU, memory, ports, roles)
│
▼
Task (one running instance of that blueprint)
│
▼
Service (keeps N tasks running, replaces failed ones, can sit behind an ALB)
│
▼
Cluster (logical grouping; with Fargate there are no nodes to manage inside it)

```


- **Task Definition** is the pod-spec equivalent: image, CPU/memory, port mappings, environment, logging, IAM roles.
- **Task** is a running instance of a task definition (similar to a Pod).
- **Service** keeps the desired number of tasks running and restarts failed ones (similar to a Deployment plus Service).
- **Cluster** is the logical boundary. On Fargate there are no EC2 nodes inside it.
- **Task execution role** is what ECS itself uses to pull the image and write logs. It follows the same least-privilege role pattern as the Lambda execution role.
- **Service-linked role (`AWSServiceRoleForECS`)** lets the ECS service act on your account. It is normally auto-created on first use.
- **Networking (awsvpc mode)** gives every Fargate task its own network interface in your subnet. It needs a subnet, a security group, and a public IP if the task is in a public subnet and must be reached directly.

Rough mapping from OpenShift/Kubernetes: Task Definition ≈ Pod spec, Task ≈ Pod, Service ≈ Deployment + Service, Cluster ≈ cluster minus node management.

## 3. Hands-on Lab
### Console + CLI steps
1. Tried to create cluster `learning-ecs-cluster` (Fargate) and hit a service-linked role error (see Errors table).
2. Created the role explicitly from the CLI, then retried:
```bash
aws iam create-service-linked-role --aws-service-name ecs.amazonaws.com
```
3. Created the cluster with the AWS Fargate (serverless) infrastructure option.
4. Created task definition `learning-task`: Fargate, Linux/X86_64, 0.25 vCPU / 0.5 GB, auto-created task execution role, container `web-container` using the public Nginx image on port 80.
5. Created service `learning-service` with 1 desired task in `test-vpc-2`, a public subnet, auto-assign public IP on, and a security group allowing HTTP 80 from `0.0.0.0/0`.
6. Waited for the task to reach `RUNNING`, took its public IP, opened it in the browser: the default Nginx welcome page loaded.
7. Cleanup: force-deleted the service, deleted the cluster, deregistered the task definition.

## 4. Infrastructure as Code
```hcl
# Reference only — not yet applied
resource "aws_ecs_cluster" "learning" {
  name = "learning-ecs-cluster"
}

resource "aws_ecs_task_definition" "learning" {
  family                   = "learning-task"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.ecs_execution.arn

  container_definitions = jsonencode([{
    name         = "web-container"
    image        = "public.ecr.aws/nginx/nginx:latest"
    essential    = true
    portMappings = [{ containerPort = 80 }]
  }])
}

resource "aws_ecs_service" "learning" {
  name            = "learning-service"
  cluster         = aws_ecs_cluster.learning.id
  task_definition = aws_ecs_task_definition.learning.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = [aws_subnet.public.id]
    security_groups  = [aws_security_group.web.id]
    assign_public_ip = true
  }
}
```

## 5. Security Best Practices (DevSecOps lens)
- [x] Used a dedicated task execution role scoped to pulling images and writing logs
- [x] Fargate removes OS patching and node hardening from the operator's plate
- [x] Cleaned up the service and cluster immediately after the lab
- [ ] The lab security group allowed HTTP from `0.0.0.0/0` directly to the task. In production, put tasks in private subnets behind an ALB and allow traffic only from the ALB's security group.
- [ ] Used `nginx:latest` from a public registry. In production, pin image digests/tags and pull from a private ECR repo with scan-on-push.
- [ ] Not yet covered: task roles (the app's own permissions, separate from the execution role) and secrets injection from Secrets Manager.

## 6. Errors I Hit & How I Debugged Them
| Error / Symptom | Root Cause | Fix | Notes |
|---|---|---|---|
| `Unable to assume the service linked role. Please verify that the ECS service linked role exists.` on cluster creation | The ECS service-linked role (`AWSServiceRoleForECS`) had not been auto-created in this account yet | Ran `aws iam create-service-linked-role --aws-service-name ecs.amazonaws.com`, then retried cluster creation | If the CLI reports the role already exists, the console error was a transient glitch instead |

## 7. Cost Gotchas
- Fargate bills per second for the vCPU and memory a task uses (with a one-minute minimum), so a forgotten service keeps billing.
- A public IPv4 address attached to a task is billed hourly too.
- Deleting the cluster without deleting the service first is not allowed, so remove services first.
- CloudWatch log groups created for tasks persist and cost a little in storage until deleted.

## 8. CLI Cheat Sheet
```bash
# List clusters and services
aws ecs list-clusters
aws ecs list-services --cluster learning-ecs-cluster

# See running tasks
aws ecs list-tasks --cluster learning-ecs-cluster

# Scale a service to zero (stops billing without deleting it)
aws ecs update-service --cluster learning-ecs-cluster --service learning-service --desired-count 0

# Delete service, then cluster
aws ecs delete-service --cluster learning-ecs-cluster --service learning-service --force
aws ecs delete-cluster --cluster learning-ecs-cluster
```

## 9. Further Reading
- [Amazon ECS Docs](https://docs.aws.amazon.com/ecs/)
- [AWS Fargate Docs](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/AWS_Fargate.html)
- [ECS Task Roles vs Execution Roles](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task-iam-roles.html)