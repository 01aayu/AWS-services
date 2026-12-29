# Amazon CloudWatch

## What it is
CloudWatch is the AWS service for metrics, logs, alarms and dashboards.

## Core concepts
| Term | Meaning |
|---|---|
| Namespace | Container for metrics, e.g. `AWS/EC2`, `CWAgent` |
| Dimension | Key-value pair that identifies a metric, e.g. `InstanceId` |
| Log group / stream | Group holds the retention and filters; a stream is one source |
| Metric filter | Turns matching log lines into a metric (new logs only) |
| Alarm states | `OK`, `In alarm`, `Insufficient data` |
| M out of N | M of the last N periods must breach before the alarm fires |

## Lab architecture
EC2 (nginx + CloudWatch agent) → metrics and logs → metric filter → alarm → SNS email, plus a dashboard.

No SSH key and no inbound rules: access was through SSM Session Manager.

![Dashboard](dashboard.png)

## Steps

### 1. IAM role and instance
- Role `cw-lab-role`: `CloudWatchAgentServerPolicy`, `AmazonSSMManagedInstanceCore`
- Amazon Linux 2023, `t3.micro`, default VPC, public IP, security group with no inbound rules

```bash
sudo dnf install -y nginx amazon-cloudwatch-agent
sudo systemctl enable --now nginx
```

EC2 gives CPU, network and status checks by default. Memory and disk space usage need the agent.

### 2. CloudWatch agent
Config at `/opt/aws/amazon-cloudwatch-agent/etc/cw-lab.json`:

```json
{
  "agent": { "metrics_collection_interval": 60 },
  "metrics": {
    "append_dimensions": { "InstanceId": "${aws:InstanceId}" },
    "metrics_collected": {
      "mem": { "measurement": ["mem_used_percent"] },
      "disk": { "measurement": ["used_percent"], "resources": ["/"] }
    }
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          { "file_path": "/var/log/nginx/access.log", "log_group_name": "/cw-lab/nginx/access", "log_stream_name": "{instance_id}" },
          { "file_path": "/var/log/nginx/error.log", "log_group_name": "/cw-lab/nginx/error", "log_stream_name": "{instance_id}" }
        ]
      }
    }
  }
}
```

```bash
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a fetch-config -m ec2 -c file:/opt/aws/amazon-cloudwatch-agent/etc/cw-lab.json -s
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a status
```

Set log group retention (the default is never expire).

### 3. Logs Insights and metric filter
```
parse @message '"* * *" * ' as method, path, protocol, status
| stats count(*) as requests by status, path
```

Metric filter on `/cw-lab/nginx/access`:

```
[ip, id, user, timestamp, request, status_code=404, size, ...]
```

Namespace `CWLab`, metric `Nginx404Count`, value `1`, default `0`.

### 4. Alarm
`Nginx404Count`, Sum, 1 minute, greater than 5, 1 out of 1, missing data treated as good, SNS email.

```bash
for i in {1..20}; do curl -s -o /dev/null localhost/missing; done
```

Result: alarm email received.

### 5. Dashboard
CPU, memory, disk, 404 count and alarm status.

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `CWAgent` not visible in the console | `aws cloudwatch list-metrics --namespace CWAgent` showed the metrics existed. It sits under Custom namespaces |
| 404 graph showed a single dot | All requests landed in one 1-minute period |
| 404 widget showed 0.5 | Wrong statistic for a count. Changed to Sum to get 20 |

## Cleanup
Dashboard → alarm → SNS subscription and topic → log groups → EC2 instance → security group → IAM role.

Custom metrics can't be deleted; they age out.

## Security notes
- Session Manager avoids open ports and SSH keys
- Logs can contain client IPs and request paths, so control access and retention