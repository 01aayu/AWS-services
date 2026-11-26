# EKS (Elastic Kubernetes Service)

**Phase:** 02 - Compute
**Status:** ✅ Completed

---

## 1. What it is & when to use it

EKS is AWS's managed Kubernetes. AWS runs the control plane (API server and etcd) across multiple AZs in its own account, and I run and pay for the worker nodes. I'd use it when a team needs Kubernetes specifically (portability, the Kubernetes ecosystem, existing manifests/Helm charts) and wants AWS to own control plane availability and patching. If the workload is a handful of containers with no Kubernetes requirement, ECS/Fargate is simpler and cheaper to operate. The closest on-prem comparison is a managed OpenShift offering: you never touch the control plane machines, but you still own node capacity, networking and access design.

## 2. Core Concepts

- **Control plane vs data plane:** control plane is AWS-managed (about $0.10/hr per cluster). Data plane is my nodes (managed node group = an Auto Scaling group managed by EKS), Fargate, or self-managed nodes.
- **VPC CNI:** every pod gets a real VPC IP (a secondary IP on the node's ENI). Pods are visible to security groups, flow logs and VPC routing. No overlay network.
- **Service type LoadBalancer:** creates a real AWS load balancer. Traffic path is LB -> NodePort -> `kube-proxy` -> pod. The default in-tree controller makes a Classic ELB. ALB/NLB need the AWS Load Balancer Controller.
- **Node IAM role:** nodes pull from private ECR using the node role (ECR read policy), so there are no `imagePullSecrets` or stored credentials.
- **Two access gates:** (1) IAM must allow the EKS API call (`eks:DescribeCluster` etc.); (2) an **access entry** maps the IAM principal to Kubernetes permissions (e.g. `AmazonEKSClusterAdminPolicy`). A valid IAM identity with no access entry cannot use the cluster.
- **eksctl:** CLI that generates CloudFormation stacks for the cluster and node group, so teardown goes through eksctl/CloudFormation.

```
Internet
   |  :80
[ Classic ELB ]  (public subnets)
   |  NodePort 31168
+------------------- VPC 192.168.0.0/16 -------------------+
|  Node A (t3.medium)            Node B (t3.medium)        |
|   - hello-app pod              - hello-app pod           |
|   - kube-proxy, aws-node       - kube-proxy, aws-node    |
|   - pods use VPC IPs (CNI)     - coredns, metrics-server |
+----------------------------------------------------------+
        |  node IAM role pulls image
   [ Private ECR: learning/hello-app@sha256:... ]

EKS control plane (AWS-managed, outside my VPC) <-> nodes via cluster SG / ENIs
```

## 3. Hands-on Lab

Built a 2-node cluster, ran my own ECR image on it behind a load balancer, inspected networking and access, then deleted everything in the same sitting.

### Console steps
1. Logged in as `aayush-admin`, region us-east-2, opened CloudShell (the CLI-only user has no EKS/CloudFormation permissions).
2. Watched CloudFormation while `eksctl` ran: stack `eksctl-learning-eks-cluster` (VPC, subnets, NAT gateway, IAM role, control plane, add-ons), then the node group stack.
3. Checked EC2 -> Load Balancers: Classic LB in public subnets, both nodes `InService`, security group allows port 80.
4. Checked EKS -> learning-eks -> Access: creator (`aayush-admin`) has cluster admin through an access entry.
5. Cleanup: verified in CloudFormation that no `eksctl-learning-eks-*` stacks remain. Never delete the cluster from the EKS console when eksctl created it.

### CLI steps
```bash
# eksctl install in CloudShell (Linux)
mkdir -p ~/bin && curl -sL "https://github.com/eksctl-io/eksctl/releases/latest/download/eksctl_Linux_amd64.tar.gz" | tar xz -C ~/bin && export PATH=$PATH:~/bin

# Confirm identity before creating anything
aws sts get-caller-identity

# Create the cluster (~15-20 min)
eksctl create cluster -f cluster.yaml

# Verify
kubectl get nodes -o wide
kubectl get pods -A -o wide

# Find the image tag/digest in ECR (text output handles untagged images)
aws ecr describe-images --region us-east-2 --repository-name learning/hello-app \
  --query "imageDetails[].[imageTags[0],imageDigest,imagePushedAt]" --output text

# Deploy, substituting the account ID at apply time only
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
sed "s/<ACCOUNT_ID>/$ACCOUNT_ID/" hello-app.yaml | kubectl apply -f -
kubectl get pods -o wide
kubectl get events --sort-by=.lastTimestamp | grep -i pull
kubectl get svc hello-app -w
curl -I http://<ELB-HOSTNAME>

# Load balancer details
aws elb describe-load-balancers --region us-east-2 --load-balancer-names <LB-NAME>
aws elb describe-instance-health --region us-east-2 --load-balancer-name <LB-NAME>

# Access model
aws eks list-access-entries --region us-east-2 --cluster-name learning-eks
aws eks list-associated-access-policies --region us-east-2 --cluster-name learning-eks \
  --principal-arn arn:aws:iam::<ACCOUNT_ID>:user/aayush-admin

# Cleanup (service first so the AWS load balancer is removed)
kubectl delete svc hello-app
kubectl delete deployment hello-app
eksctl delete cluster -f cluster.yaml
```

## 4. Infrastructure as Code

This lab used `eksctl`, which generates CloudFormation. A hand-written CloudFormation/Terraform version is planned as a follow-up.

```yaml
# cluster.yaml
apiVersion: eksctl.io/v1alpha5
kind: ClusterConfig
metadata:
  name: learning-eks
  region: us-east-2
managedNodeGroups:
  - name: ng-1
    instanceType: t3.medium   # x86 so the linux/amd64 image runs
    desiredCapacity: 2
    minSize: 2
    maxSize: 2
```

```yaml
# hello-app.yaml (image pinned by digest, account ID left as a placeholder)
apiVersion: apps/v1
kind: Deployment
metadata:
  name: hello-app
spec:
  replicas: 2
  selector:
    matchLabels:
      app: hello-app
  template:
    metadata:
      labels:
        app: hello-app
    spec:
      containers:
        - name: hello-app
          image: <ACCOUNT_ID>.dkr.ecr.us-east-2.amazonaws.com/learning/hello-app@sha256:<DIGEST>
          ports:
            - containerPort: 80
          resources:
            requests:
              cpu: 50m
              memory: 64Mi
---
apiVersion: v1
kind: Service
metadata:
  name: hello-app
spec:
  type: LoadBalancer
  selector:
    app: hello-app
  ports:
    - port: 80
      targetPort: 80
```

## 5. Security Best Practices (DevSecOps lens)
- [x] Least privilege applied? Cluster work done as `aayush-admin` from CloudShell. The CLI-only user was denied `eks:DescribeCluster` and has no access entry (no EKS access by default). Gap: the admin identity has cluster-admin, so a real setup would use scoped access entries.
- [ ] Encryption at rest / in transit? Not configured in this lab. Next: envelope encryption of Kubernetes secrets with a KMS key, and TLS on the load balancer (the demo served plain HTTP on port 80).
- [ ] Logging & monitoring enabled? Control plane logging was **off** (eksctl default). Enable with `eksctl utils update-cluster-logging` for audit/authenticator logs.
- [x] Public exposure reviewed? Found three exposures: ELB open to `0.0.0.0/0` on port 80, public API endpoint (`publicAccess=true`), and nodes in public subnets with public IPs. Fixes: internal LB or restricted source CIDRs, restrict endpoint CIDRs/private access, `privateNetworking: true` for nodes.
- [x] Image provenance: image pinned by **digest** rather than tag, from a private ECR repo with scan on push.
- Resilience note: both CoreDNS pods landed on one node, so a node failure briefly takes cluster DNS down. Use topology spread or anti-affinity.
- Redact the AWS account ID (`<ACCOUNT_ID>`) and genericize ELB hostnames before committing.

## 6. Errors I Hit & How I Debugged Them

| Error / Symptom | Root Cause | Fix | Notes |
|---|---|---|---|
| `zsh: exec format error: eksctl` | Ran the Linux binary on my Mac (the prompt showed the Mac hostname, not CloudShell) | Removed it; ran the install in CloudShell (Linux) | Check the prompt before pasting install commands |
| `AlreadyExistsException: Stack [eksctl-learning-eks-cluster] already exists` | Leftover stack from an earlier attempt in `ROLLBACK_COMPLETE`; eksctl cannot reuse it | Found the cause, deleted the stack, re-ran create | `eksctl get cluster` showed none, so no cluster was billing |
| Stack event: `NotStabilized ... reached unexpected status DELETING` | The cluster was deleted from the **EKS console** while CloudFormation was still creating it | CloudTrail `DeleteCluster` by `aayush-admin` confirmed it; deleted the dead stack | Tear down eksctl-created clusters via eksctl/CloudFormation only |
| `cannot be deleted while TerminationProtection is enabled` | Termination protection was on for the stack | `aws cloudformation update-termination-protection --no-enable-termination-protection`, then delete | |
| `aws: [ERROR]: Row should have 2 elements` on `ecr describe-images --output table` | Untagged images return null `imageTags` | Use `imageTags[0]` with `--output text` | Untagged leftovers from the provenance build |
| `No resources found` on `kubectl describe pod -l app=hellp-app` | Typo in the label selector | Fixed the label (`hello-app`) | Selectors fail silently |
| `AccessDeniedException` for `aayush-cli` on `eks:DescribeCluster` | No identity-based policy allows it (expected) | Used `aayush-admin` via CloudShell | Demonstrates access gate 1 |

## 7. Cost Gotchas
- Control plane about $0.10/hr whether or not any node is running.
- 2 x `t3.medium` nodes plus a NAT gateway (about $0.045/hr) brought the lab to roughly $0.23/hr. eksctl's default puts nodes in public subnets, so the NAT gateway was billed but unused.
- The Service creates a **load balancer outside CloudFormation**. Delete the Service **before** the cluster, or the leftover LB can block VPC deletion and keep billing.
- A failed create can leave a dead stack, but verify nothing billable survived: check NAT gateways and Elastic IPs.
- Build and delete in a single sitting. Verify with `eksctl get cluster`, NAT gateways and Elastic IPs afterwards.

## 8. CLI Cheat Sheet
```bash
eksctl create cluster -f cluster.yaml
eksctl get cluster --region us-east-2
eksctl delete cluster -f cluster.yaml
aws eks update-kubeconfig --region us-east-2 --name learning-eks
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get svc
kubectl get events --sort-by=.lastTimestamp
kubectl describe pod <pod>
aws eks list-access-entries --region us-east-2 --cluster-name learning-eks
aws cloudformation describe-stack-events --region us-east-2 --stack-name <stack> \
  --query "StackEvents[?contains(ResourceStatus,'FAILED')].[LogicalResourceId,ResourceStatusReason]" --output table
aws cloudtrail lookup-events --region us-east-2 \
  --lookup-attributes AttributeKey=EventName,AttributeValue=DeleteCluster
```

## 9. Further Reading
- [Amazon EKS User Guide](https://docs.aws.amazon.com/eks/latest/userguide/)
- [eksctl documentation](https://eksctl.io/)
- [EKS access entries](https://docs.aws.amazon.com/eks/latest/userguide/access-entries.html)
- [Amazon VPC CNI plugin](https://docs.aws.amazon.com/eks/latest/userguide/managing-vpc-cni.html)
- [EKS Best Practices Guide](https://aws.github.io/aws-eks-best-practices/)