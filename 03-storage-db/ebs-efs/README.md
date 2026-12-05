# EBS and EFS

Block storage (EBS) and shared file storage (EFS) on AWS, proven hands-on: attach, format and mount a volume, move data across AZs with a snapshot, then mount one file system on two instances in different AZs.

## What and why

| | EBS | EFS |
|---|---|---|
| Type | Block storage (a raw disk) | Managed NFS file system |
| Scope | One AZ | Regional, mount target per AZ |
| Attach to | One instance at a time (Multi-Attach is a niche exception) | Thousands of instances at once |
| Needs formatting | Yes (`mkfs`) | No |
| Capacity | Fixed size you choose | Elastic, grows and shrinks |
| Billing | Provisioned GB | GB actually stored |
| Typical use | Boot disks, databases | Shared content, home dirs, shared config |

## Lab environment

- Region: `us-east-2` (Ohio)
- Network: default VPC (public subnets in each AZ already exist)
- Instances: `ebsefs-a` (AZ a) and `ebsefs-b` (AZ b), Amazon Linux 2023, `t3.micro`
- Security group: `ebsefs-sg`

## Part 1: EBS

### 1. Baseline

```bash
lsblk
```

Only the 8 GB root disk (`nvme0n1`) is present.

### 2. Create and attach a volume

- Created a 1 GiB `gp3` volume in the **same AZ** as `ebsefs-a`
- Attached it to `ebsefs-a`
- On Nitro instances the device appears as `nvme1n1`, not the `/dev/sdf` name chosen in the console

### 3. Format, mount, write

```bash
sudo file -s /dev/nvme1n1        # "data" means no filesystem yet
sudo mkfs -t xfs /dev/nvme1n1    # wipes the device: only run on a new volume
sudo mkdir /data
sudo mount /dev/nvme1n1 /data
df -h /data
echo "hello from ebsefs-a, written $(date)" | sudo tee /data/proof.txt
```

### 4. Persistence across detach and reattach

```bash
sudo umount /data                # always unmount before detaching
```

Detached the volume in the console, confirmed `nvme1n1` vanished from `lsblk`, reattached, and remounted **without** `mkfs`:

```bash
sudo mount /dev/nvme1n1 /data
cat /data/proof.txt
```

The original timestamp was intact, so the data lives on the volume, not the instance.

### 5. Snapshot and cross-AZ restore

```bash
sync                             # flush pending writes first
```

- Created a snapshot of the volume and waited for **Completed**
- Created a new volume from the snapshot in the **other AZ** (`ebsefs-b`'s AZ)
- Attached it to `ebsefs-b`, mounted it (no `mkfs`), and read the same `proof.txt`

A volume cannot move between AZs, but a snapshot is stored regionally, so it can seed a volume in any AZ of the region (or be copied to another region).

## Part 2: EFS

### 1. Allow NFS in the security group

Added a **separate new rule** to `ebsefs-sg`:

| Type | Port | Source |
|---|---|---|
| SSH | 22 | my IP `/32` |
| NFS | 2049 | `ebsefs-sg` (the group itself) |

Referencing the group as the source means only members of the group can speak NFS, with no IP ranges opened.

### 2. Create the file system

- Name `ebsefs-lab`, Standard storage class, Elastic throughput
- One **mount target per AZ** (both AZs), each using `ebsefs-sg` instead of the VPC `default` SG

### 3. Mount on both instances

```bash
sudo dnf install -y amazon-efs-utils
sudo mkdir /efs
sudo mount -t efs -o tls fs-<FILE_SYSTEM_ID>:/ /efs
df -h /efs
```

```
Filesystem      Size  Used Avail Use% Mounted on
127.0.0.1:/     8.0E     0  8.0E   0% /efs
```

- `8.0E` (8 EiB): EFS has no fixed capacity, so `df` shows a theoretical maximum
- `127.0.0.1:/`: the `-o tls` option runs a local stunnel proxy, so traffic goes to localhost and is encrypted in transit to EFS

### 4. Proof of sharing

```bash
# on ebsefs-a
echo "written on A, $(date)" | sudo tee /efs/shared.txt
# on ebsefs-b
cat /efs/shared.txt
echo "written on B, $(date)" | sudo tee -a /efs/shared.txt
# on ebsefs-a
cat /efs/shared.txt              # shows both lines
```

Two instances in different AZs read and wrote the same file.

## Debugging notes

### Security group rule errors (two directions)

- `You may not specify an IPv4 CIDR for an existing referenced group id rule`
- `You may not specify a referenced group id for an existing IPv4 CIDR rule`

A rule's source type cannot be switched between a CIDR and a security group by editing it. The first error came from editing the default SG's self-referencing rule, the second from editing the SSH row. **Fix:** leave existing rules alone and click **Add rule** to create a new row, and use a dedicated SG instead of `default`.

### EFS mount timeout

```
Mount attempt 1/3 failed due to timeout after 15 sec
```

A **timeout (hang)** means packets are being dropped, as with NACL and SG issues, whereas a refusal would mean the packet reached a host that rejected it. The cause was the network path to the mount target: NFS (TCP 2049) was not allowed from the instance's security group to the mount target, and/or the mount targets were still using the `default` SG. After adding the NFS rule referencing `ebsefs-sg` and attaching `ebsefs-sg` to the mount targets, the mount succeeded.

Checklist for next time:

1. Mount target exists in the instance's AZ and is **Available**
2. Mount target SG allows inbound TCP 2049 from the instance's SG
3. Instance actually uses that SG
4. `nc -zv -w 5 fs-<ID>.efs.us-east-2.amazonaws.com 2049` to test reachability

## Security notes

- EFS mounted with TLS (`-o tls`) for encryption in transit
- NFS allowed only from the lab security group, never from `0.0.0.0/0`
- SSH limited to a single `/32`
- Not covered: encryption at rest with a KMS key, EFS access points, and file system policies

## Not covered

- Persisting the EBS mount across reboots (`/etc/fstab` with the UUID and `nofail`)
- EBS volume resizing and type changes
- EFS lifecycle management and storage classes

## Cost and cleanup

Everything here is billable until deleted, and snapshots keep billing after the source volume is gone. Cleanup order:

1. Unmount `/efs` and `/data`
2. Delete the EFS file system (removes its mount targets)
3. Delete both EBS volumes
4. Delete the snapshot
5. Terminate both instances
6. Delete `ebsefs-sg` last, since it cannot be deleted while anything still references it

Verified that Volumes, Snapshots, Instances and EFS are all empty in `us-east-2`.

## Key takeaways

- An EBS volume is tied to one AZ; a snapshot is how data crosses AZs
- Attaching a volume gives you a raw block device, so it needs `mkfs` and `mount` before use, and never run `mkfs` on a volume with data
- Unmount before detaching
- EFS is regional with a mount target per AZ and is mounted by many instances at once
- A security group can reference itself as a source, which is a clean way to scope access between related resources
- Hang vs refusal is the first diagnostic split for network problems