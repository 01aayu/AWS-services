# Amazon DynamoDB

Serverless key-value and document database. There is no VPC, subnet group or security group to manage: access is controlled entirely through IAM and the table's key design.

## What I built

A table called `learning-orders` in `us-east-2`, used to model an order history.

| Setting | Value |
|---|---|
| Partition key | `customer_id` (String) |
| Sort key | `order_date` (String) |
| Capacity mode | On-demand (switched to provisioned for one experiment, then back) |
| GSI | `status-order_date-index` (partition key `status`, sort key `order_date`, projection ALL) |
| TTL attribute | `expires_at` (Number, Unix epoch seconds) |

## Core concepts

- **Design the table around access patterns.** DynamoDB can only query efficiently by key. The question "how will I read this data?" has to be answered before the table is created.
- **Partition key** is hashed to choose a physical partition. **Sort key** keeps items with the same partition key in order, which makes "all orders for a customer, newest first" cheap.
- The **primary key is unique**. Two items can never share the same partition key and sort key.
- Values are typed on the wire: `S` string, `N` number (sent as a string), `BOOL` boolean.

## Lab 1: CRUD and what a primary key means

```bash
aws dynamodb put-item --table-name learning-orders --region us-east-2 \
  --item '{"customer_id":{"S":"C001"},"order_date":{"S":"2026-12-01"},"amount":{"N":"499"},"status":{"S":"PLACED"}}'
```

| Experiment | Result |
|---|---|
| `get-item` with only the partition key | `ValidationException: The provided key element does not match the schema` |
| `put-item` on an existing key | No error. The item was **silently overwritten** (`amount` became 9999) |
| Same `put-item` with `--condition-expression "attribute_not_exists(customer_id)"` | `ConditionalCheckFailedException` |
| `update-item` using the attribute name `status` directly | Fails: `status` is a reserved word. Use `#s` in `--expression-attribute-names` |

**Lessons**

- `get-item` needs the full primary key. Fetching by only the partition key is a Query.
- A plain `put-item` is an **upsert**. Use a condition expression whenever overwriting would be a bug.
- Reserved words must be escaped with expression attribute names (`#s`) and values with placeholders (`:new`).

## Lab 2: Query vs Scan

Seeded the table with 33 items and compared the same table read four ways.

| Operation | Items returned | Items read | Capacity used |
|---|---|---|---|
| Query (`customer_id = C001`) | 2 | 2 | 0.5 |
| Scan | 33 | 33 | 2.0 |
| Scan with filter (`status = SHIPPED`) | 1 | 33 | 2.0 |
| Query on the GSI (`status = SHIPPED`) | 1 | 1 | 0.5 |

**Lessons**

- A **filter expression runs after the read**. You are billed for everything scanned, not for what is returned. `Count: 1` with `ScannedCount: 33` means 33 items were paid for.
- Query cost follows the size of the result. Scan cost follows the size of the whole table.
- Use Query by default for application reads. Scan is acceptable for tiny tables, exports, migrations and one-off admin jobs.
- 0.5 RCU is the minimum charge for an eventually consistent read of up to 4 KB.

## Lab 3: Global Secondary Index

Created `status-order_date-index` so orders can be queried by status instead of by customer.

```bash
aws dynamodb update-table --table-name learning-orders --region us-east-2 \
  --attribute-definitions AttributeName=status,AttributeType=S AttributeName=order_date,AttributeType=S \
  --global-secondary-index-updates '[{"Create":{"IndexName":"status-order_date-index","KeySchema":[{"AttributeName":"status","KeyType":"HASH"},{"AttributeName":"order_date","KeyType":"RANGE"}],"Projection":{"ProjectionType":"ALL"}}}]'
```

- The index goes through `CREATING` (backfilling existing items) before it becomes `ACTIVE`.
- After updating an order's status on the **base table**, the GSI query count went from 1 to 2 with no action on the index. DynamoDB propagates every table write to each GSI automatically.
- A GSI can only be written through the base table, never directly.

**Lessons**

- GSIs are **eventually consistent**. Strongly consistent reads are only possible on the base table.
- A GSI costs extra storage and extra write capacity, because every table write is repeated on the index.
- A GSI has its own throughput. If the index is under-provisioned, **writes to the base table are throttled too**.
- Project only what is needed (`KEYS_ONLY` or `INCLUDE`) in real tables, since `ALL` duplicates every attribute.

### Why `status` is a poor partition key

`status` has about 5 distinct values, so millions of items concentrate on a handful of key values. Each physical partition has a ceiling of roughly 1,000 writes/sec and 3,000 reads/sec, so a hot key throttles even when the table as a whole is mostly idle. A good partition key has high cardinality and evenly distributed access. `status` was acceptable here only because the lab has 33 items. In production, use a different index key or write sharding such as `status#bucket`.

## Lab 4: Capacity modes and throttling

Switched the table and the GSI from on-demand to provisioned with 1 RCU and 1 WCU, then ran 800 parallel writes.

```bash
aws dynamodb update-table --table-name learning-orders --region us-east-2 \
  --billing-mode PROVISIONED \
  --provisioned-throughput ReadCapacityUnits=1,WriteCapacityUnits=1 \
  --global-secondary-index-updates '[{"Update":{"IndexName":"status-order_date-index","ProvisionedThroughput":{"ReadCapacityUnits":1,"WriteCapacityUnits":1}}}]'

export AWS_MAX_ATTEMPTS=1
seq 1 800 | xargs -P 10 -I{} sh -c 'aws dynamodb put-item ... '
```

| Measure | Value |
|---|---|
| Items before the test | 33 |
| Items after the test | 399 |
| Writes that succeeded | 366 |
| Writes throttled | about 434 (800 minus 366) |

**Lessons**

- A table in provisioned mode needs its indexes provisioned too.
- **Burst capacity** (about 5 minutes of unused capacity, roughly 300 units) absorbs the first few hundred writes, so a short test does not throttle.
- The AWS CLI **silently retries throttled calls**. `AWS_MAX_ATTEMPTS=1` was needed to see the failures.
- Provisioned mode is cheaper at steady load but throttles above the limit. On-demand scales automatically and costs more per request.
- After the experiment, the table was switched back to `PAY_PER_REQUEST`. Unset `AWS_MAX_ATTEMPTS` afterwards so the CLI retries normally again.

## Lab 5: TTL

```bash
aws dynamodb update-time-to-live --table-name learning-orders --region us-east-2 \
  --time-to-live-specification "Enabled=true,AttributeName=expires_at"
```

Created three items with expiry times of 1 hour ago, 1 hour from now and 1 day from now.

- The expired item was **still returned** by both Query and `get-item`, hours after its expiry time.
- Adding `--filter-expression "expires_at > :now"` hid it.

**Lessons**

- TTL deletion is lazy. AWS removes expired items in the background, typically within days, and until then they are fully readable.
- Application code must filter on `expires_at > :now` if expired data is invalid (sessions, tokens).
- The attribute must be a **Number** in Unix epoch **seconds**. A string or a value in milliseconds will never expire.
- TTL deletions consume no write capacity.

## Lab 6: Least-privilege IAM

Gave the CLI-only user access to this table and nothing else.

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "LearningOrdersAppAccess",
      "Effect": "Allow",
      "Action": [
        "dynamodb:GetItem",
        "dynamodb:PutItem",
        "dynamodb:UpdateItem",
        "dynamodb:Query"
      ],
      "Resource": [
        "arn:aws:dynamodb:us-east-2:<ACCOUNT_ID>:table/learning-orders",
        "arn:aws:dynamodb:us-east-2:<ACCOUNT_ID>:table/learning-orders/index/*"
      ]
    }
  ]
}
```

| Command as the CLI user | Result |
|---|---|
| `query` on the table | Allowed |
| `query` on the GSI | Allowed |
| `scan` | `AccessDeniedException` |
| `delete-item` | `AccessDeniedException` |
| `describe-table` | `AccessDeniedException` |

Each denial ended with "because no identity-based policy allows the dynamodb:X action", which is an **implicit deny**. An explicit deny reads differently.

**Lessons**

- Querying a GSI is authorized against the **index ARN** (`.../index/*`), so the table ARN alone does not cover it.
- Leaving out `Scan` and `DeleteItem` limits the damage from a bug or a leaked key.
- An application serving orders rarely needs `DescribeTable`, `Scan` or `DeleteItem`.
- The error message names the exact action, resource and identity, which makes it the fastest way to find the missing permission.
- Error messages contain the account ID. Redact it before sharing or committing.

## Cleanup

```bash
aws dynamodb delete-table --table-name learning-orders --region us-east-2
aws iam detach-user-policy --user-name <CLI_USER> --policy-arn arn:aws:iam::<ACCOUNT_ID>:policy/dynamodb-learning-orders-policy
aws iam delete-policy --policy-arn arn:aws:iam::<ACCOUNT_ID>:policy/dynamodb-learning-orders-policy
aws dynamodb list-tables --region us-east-2
aws dynamodb list-backups --region us-east-2
```

Verified: no tables and no backups remain, and the policy has been detached and deleted. Deleting the table also deletes its GSI.

## Cheat sheet

| Need | Use |
|---|---|
| Fetch one item | `get-item` with the full primary key |
| All items for one partition key | `query` |
| All items, no key | `scan` (avoid in request paths) |
| Look up by a non-key attribute | GSI |
| Insert only if absent | `--condition-expression "attribute_not_exists(<key>)"` |
| Auto-expire items | TTL (and still filter on read) |
| Unpredictable traffic | On-demand |
| Steady, predictable traffic | Provisioned with autoscaling |

## Key takeaways

1. Model the table around access patterns, not around the data's shape.
2. Query by key, and treat Scan as a last resort. A filter does not reduce what you pay for.
3. A put overwrites silently. Use conditions when that would be a bug.
4. Pick a partition key with many distinct, evenly used values to avoid hot partitions.
5. A GSI is a second copy of the data. It is eventually consistent, costs extra, and has its own throughput.
6. TTL cleans up storage but does not hide expired items from reads.
7. Scope IAM to the table and index ARNs and grant only the actions the application needs.
8. Delete everything billable at the end of the lab and verify it.