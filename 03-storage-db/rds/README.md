# Amazon RDS (PostgreSQL)

## What it is

Managed relational database service. AWS runs the instance, OS patching, backups and failover. You choose the engine, size and network placement. This lab uses **RDS for PostgreSQL** (not Aurora) in a Single-AZ → Multi-AZ conversion with a live failover test.

## Lab goal

- Run a private PostgreSQL instance reachable only from an EC2 client
- Prove the access path with security-group-to-security-group rules
- Convert Single-AZ to Multi-AZ and prove failover with DNS and data checks

## Environment

- Region: `us-east-2`
- VPC: default VPC
- Client: Amazon Linux 2023 EC2 in `us-east-2a`, `postgresql15` client
- DB: PostgreSQL 18.x on a burstable ARM instance (`db.t4g.micro` class), gp3 20 GiB, encryption on
- Initial DB name `labdb`, master user `postgres`, password not stored in the repo

## Architecture

```
Me (SSH, My IP only)
   |
EC2 client  [rds-lab-ec2-sg]  (us-east-2a)
   |  TCP 5432 (source = rds-lab-ec2-sg)
   v
RDS PostgreSQL  [rds-lab-db-sg]
   primary  us-east-2a  <--sync replication-->  standby  us-east-2b
   (public access: No, subnet group spans 2a + 2b)
```

## Steps performed

1. Launched the EC2 client with its own SG (`rds-lab-ec2-sg`: SSH 22 from my IP only) and installed `postgresql15`.
2. Created `rds-lab-db-sg` with one inbound rule: PostgreSQL 5432, **source = `rds-lab-ec2-sg`** (not a CIDR).
3. Created DB subnet group `rds-lab-subnet-group` with one subnet in `us-east-2a` and one in `us-east-2b`.
4. Created the DB: RDS PostgreSQL, full configuration, single DB instance, Single-AZ, public access **No**, SG `rds-lab-db-sg` only, AZ `us-east-2a`, "Don't connect to an EC2 compute resource".
5. Connected from EC2 and wrote and read a row:
   ```sql
   CREATE TABLE lab_test (id serial PRIMARY KEY, note text, created_at timestamptz DEFAULT now());
   INSERT INTO lab_test (note) VALUES ('hello from rds lab');
   SELECT * FROM lab_test;
   SELECT inet_server_addr(), version();
   ```
6. Resolved the endpoint with `dig +short <endpoint>` and got a **private** IP, confirming the DB is only reachable inside the VPC.
7. Converted to Multi-AZ via Modify (Multi-AZ DB instance deployment, apply immediately). Waited for the standby to be built.
8. Ran a DNS watch loop on EC2:
   ```bash
   while true; do date +%T; dig +short <endpoint>; sleep 3; done
   ```
9. Triggered **Reboot with failover**, then re-checked data and server address.

## Failover evidence

| | Before | After |
|---|---|---|
| Primary AZ | us-east-2a | us-east-2b |
| Standby AZ | us-east-2b | us-east-2a |
| Endpoint resolves to | 172.31.A.A | 172.31.B.B |
| Endpoint hostname | unchanged | unchanged |
| `lab_test` row | present | present |

- Events log: "The user requested a failover of the DB instance", then "Multi-AZ instance failover completed".
- `inet_server_addr()` after failover matched the new DNS answer.

## Security notes

- Public access disabled; no inbound rule from the internet.
- DB SG trusts the **client SG**, so it keeps working if the client IP changes and nothing else can reach 5432.
- Storage encryption left on; credentials never committed (this repo is public).
- Endpoint IDs and IPs genericized before committing.

## Errors and lessons

- **Subnet group failed: "doesn't meet Availability Zone (AZ) coverage requirement".** Selecting two AZs in the form was not enough; the Subnets dropdown needs **at least one subnet ticked per AZ**. RDS requires two AZs even for Single-AZ DBs.
- **A plain reboot is not a failover.** My first reboot happened before the standby existed. The console showed "Multi-AZ: Yes" with an empty Secondary zone while the standby was still being built. Only start a failover once the status is Available and the Secondary zone is filled.
- **"Reboot with failover" must be ticked** explicitly.
- **The DB's IP changes, not the client's.** The hostname stays the same, which is why apps need no config change.
- **"Connect to an EC2 compute resource" auto-creates SGs** (`rds-ec2-*`, `ec2-rds-*`). I chose "Don't connect" to keep my own SG-to-SG design and a cleaner cleanup.
- **Aurora vs RDS:** the console now shows both. Aurora is a separate cluster architecture with a shared storage layer and no free tier; this lab used standard RDS.
- Performance Insights turned itself on from a form default even though I didn't want it; check the optional monitoring settings before creating.
- A `psql` 15 client connected to a PostgreSQL 18 server without issues.

## Cost notes

- Multi-AZ roughly doubles the instance cost, so Multi-AZ was enabled only for the failover test.
- Whole lab kept short and fully deleted afterwards.

## Cleanup (verified)

- Deleted the DB with no final snapshot and no retained automated backups
- Deleted `rds-lab-subnet-group`
- Terminated the EC2 instance; deleted `rds-lab-db-sg` then `rds-lab-ec2-sg`
- Checked RDS snapshots and EC2 volumes for leftovers: none

## Key takeaways

- Multi-AZ is for availability, not read scaling: the standby serves no traffic until failover.
- Failover = DNS flip of the same endpoint to the standby.
- Reference SGs by SG ID for tier-to-tier access.