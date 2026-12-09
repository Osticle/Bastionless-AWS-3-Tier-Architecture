# Architecture guide

This document explains the AWS Solutions Architecture behind this 3-tier web stack. It covers the progression from a Phase 1 single-AZ baseline to a Production Multi-AZ topology, Multi-AZ failover behavior, defense-in-depth controls, observability pipelines, and architectural cost optimization.

## 1. Phase 1 baseline to Production Multi-AZ evolution

Separating the Phase 1 baseline network from the hardened Multi-AZ stack makes each security and availability upgrade explicit.

| Capability | Phase 1 Baseline | Production Multi-AZ |
| --- | --- | --- |
| Public subnet IP assignment | Auto-assign public IPv4 enabled on public subnets | Auto-assign public IPv4 disabled across all 6 subnets |
| Private app routing | Single shared private app route table | Separate AZ1 and AZ2 private app route tables (one NAT Gateway in lab mode, dual-AZ NAT Gateways for production HA) |
| S3 private access | None | `$0` Gateway S3 VPC Endpoint attached to both private app route tables |
| Compute tier | Single EC2 instance in AZ1 with an unencrypted 8 GiB gp3 root volume | Application Load Balancer, Target Group, IMDSv2 Launch Template with encrypted 16 GiB gp3 EBS, and Auto Scaling Group (2 to 4 nodes) |
| Database hardening | Unencrypted storage, 0-day backup retention, default MySQL parameter group | KMS-encrypted storage, 7-day automated backups, 20 to 50 GiB gp3 storage autoscaling, and MySQL 8.4 parameter group enforcing TLS (`require_secure_transport`) |
| Secrets management | Database password passed directly at launch | AWS KMS-encrypted SSM Parameter Store `SecureString` parameters under `/<project>/<env>/` |
| Edge and static delivery | None | Private `frontend` and `media` S3 buckets, CloudFront Origin Access Control (OAC), SPA URL rewrite CloudFront Function, and `X-Origin-Verify` header check |
| Auditing and RBAC | None | Multi-region CloudTrail, SNS alerts, 4 CloudWatch alarms, CloudWatch dashboard, and `builders`/`auditors` IAM groups |

## 2. High availability and failover mechanics

### Decoupled `/health` and `/health/db` probes

In [`sample-app/backend/index.js`](../sample-app/backend/index.js), health checks are split into two endpoints:

- **`GET /health`.** Returns HTTP `200` (`{"status":"ok"}`) without opening a MySQL connection. The ALB Target Group probes `/health` on TCP port `8000` every 30 seconds with a 5-second timeout, 2 consecutive successes to mark healthy, and 3 consecutive failures to mark unhealthy.
- **`GET /health/db`.** Executes `SELECT 1` through the `mysql2` pool, returning HTTP `200` (`{"status":"ok","db":"up"}`) on success or HTTP `503` (`{"status":"error","db":"down"}`) on failure.

Keeping `/health` independent of MySQL prevents the Auto Scaling Group from terminating healthy compute instances during a temporary RDS failover or cold startup. Operators and external checks can still verify end-to-end RDS TLS connectivity through `/health/db`.

### Auto Scaling Group ELB health checks and grace period

The EC2 Auto Scaling Group distributes `2` to `4` `t3.micro` instances across both private application subnets (AZ1 and AZ2) using ELB health checks and a `300`-second health check grace period. That 300-second window gives EC2 user data enough time to install Node.js 20 and the MariaDB client, download `backend.tar.gz` from S3, fetch the regional RDS CA bundle, decrypt the database password from SSM Parameter Store, and start the systemd unit before ELB health failures trigger instance replacement.

The ALB Target Group uses a `30`-second deregistration delay so in-flight API requests finish during scale-in. A Target Tracking scaling policy scales capacity around `60%` average ASG CPU utilization with a `300`-second estimated instance warmup.

### Multi-AZ RDS failover

Amazon RDS runs MySQL 8.4 (`db.t3.micro`) in Multi-AZ mode across two isolated private database subnets in AZ1 and AZ2. When the primary Availability Zone fails, RDS promotes the synchronous standby and updates the database DNS target. Because [`sample-app/backend/index.js`](../sample-app/backend/index.js) initializes a lazy `mysql2` connection pool (`waitForConnections: true`, `connectionLimit: 10`), backend nodes recover database connectivity automatically without a process restart.

## 3. Defense-in-depth security controls

### Bastionless Zero-SSH via SSM Session Manager

EC2 instances launch with no SSH key pair, no public IPv4 address, and zero inbound port 22 rules. Operators open administrative shell sessions through AWS Systems Manager Session Manager using an EC2 IAM instance profile attached with the `AmazonSSMManagedInstanceCore` managed policy.

The Production Multi-AZ Launch Template also enforces Instance Metadata Service Version 2 (IMDSv2) with HTTP tokens required and a hop limit of `1`, blocking unauthenticated SSRF requests from reading IAM instance profile credentials.

### Chained Security Groups

Security Groups enforce strict tier-to-tier network chaining:

- **ALB Security Group (`alb_sg`).** Allows inbound HTTP (TCP `80`) only from the AWS-managed CloudFront origin-facing prefix list (`com.amazonaws.global.cloudfront.origin-facing`) and allows outbound TCP `8000` only to `ec2_sg`.
- **Application Security Group (`ec2_sg`).** Allows inbound TCP `8000` only from `alb_sg`.
- **Database Security Group (`rds_sg`).** Allows inbound TCP `3306` only from `ec2_sg` and defines zero egress rules, relying on stateful inspection for database replies.

### CloudFront OAC and `X-Origin-Verify`

Static assets and API requests share one Amazon CloudFront distribution:

- **S3 Origin Access Control (OAC).** Both the `frontend` and `media` S3 buckets enable all four S3 Block Public Access settings. Bucket policies grant `s3:GetObject` only to `cloudfront.amazonaws.com` when `AWS:SourceArn` matches the CloudFront distribution ARN, using SigV4 request signing.
- **SPA URL rewrite.** A CloudFront Function (`cloudfront-js-2.0`) runs at viewer request and rewrites extensionless React Router paths such as `/find`, `/post`, and `/find/details/1` to `/index.html`, while asset extensions pass directly to S3.
- **ALB origin verification.** CloudFront injects the `X-Origin-Verify` custom header on `/item*` and `/health*` requests. The ALB HTTP listener returns HTTP `403` (`"Forbidden: Direct ALB access is disabled"`) by default and forwards traffic to the Target Group only when the priority-100 listener rule matches the shared secret stored in SSM Parameter Store.

### Encryption in transit and at rest

- **RDS TLS enforcement.** A custom MySQL 8.4 DB parameter group enables `require_secure_transport` so unencrypted connections fail. At boot, EC2 user data downloads `https://truststore.pki.rds.amazonaws.com/<region>/<region>-bundle.pem` to `/etc/ssl/rds/<region>-bundle.pem`, and [`sample-app/backend/config.js`](../sample-app/backend/config.js) configures `mysql2` to verify server certificates (`rejectUnauthorized: true`).
- **At-rest encryption.** RDS storage, EC2 gp3 EBS root volumes, and S3 buckets (SSE-S3 `AES256` with S3 Bucket Keys) encrypt data at rest. Sensitive values such as the database password and the `X-Origin-Verify` secret live in AWS Systems Manager Parameter Store as `SecureString` parameters encrypted with the AWS-managed KMS key (`aws/ssm`).

### Least-privilege IAM and operator RBAC

The EC2 IAM instance profile scopes application permissions to exact S3 prefixes, SSM paths, and CloudWatch namespaces:

- `s3:GetObject` scoped to the artifacts bucket `releases/*` prefix
- `ssm:GetParameter` scoped to the environment Parameter Store path (`/<project>/<env>/*`)
- `s3:PutObject`, `s3:GetObject`, and `s3:DeleteObject` scoped to the media bucket `files/*` prefix
- `cloudwatch:PutMetricData` constrained by an IAM condition (`cloudwatch:namespace = "Bastionless3Tier/API"`)

Operator access uses two IAM RBAC groups: `builders` (scoped write access) and `auditors` (read-only inspection). The `builders` group restricts IAM role/policy management and `iam:PassRole` (`ec2.amazonaws.com`) to project-prefixed resources, and both groups attach explicit `Deny` statements on `aws-portal:*`, `billing:*`, `ce:*`, `cur:*`, `account:*`, and `budgets:*`.

## 4. Observability and auditing

### Six batched CloudWatch custom metrics

[`sample-app/backend/index.js`](../sample-app/backend/index.js) records request outcomes and high-resolution timings (`process.hrtime.bigint()`) in memory and flushes them in a single `PutMetricData` batch every `CW_FLUSH_INTERVAL_MS` (default `60000` ms, floor `30000` ms) and on `SIGTERM`/`SIGINT` shutdown under namespace `Bastionless3Tier/API` (`Environment = prod`):

| Metric name | Unit | Collection behavior |
| --- | --- | --- |
| `RequestCount` | `Count` | Incremented on every finished HTTP response |
| `Error4xxCount` | `Count` | Incremented when status code is `400` to `499` |
| `Error5xxCount` | `Count` | Incremented when status code is `500` or higher |
| `ItemWriteCount` | `Count` | Incremented after successful `POST /item` and `DELETE /item/:id` database writes |
| `DbErrorCount` | `Count` | Incremented whenever `pool.query()` throws an error |
| `ApiLatencyMs` | `Milliseconds` | Emitted via `StatisticValues` (`SampleCount`, `Sum`, `Minimum`, `Maximum`) when requests occurred in the interval |

### CloudWatch dashboard, alarms, SNS, and CloudTrail

The observability layer combines proactive alerting, a single-pane dashboard, and tamper-evident audit logging:

- **CloudWatch dashboard.** Four metric widgets track custom API requests and errors, custom `ApiLatencyMs`, ASG CPU utilization and `CPUCreditBalance`, and RDS CPU utilization and `FreeStorageSpace`.
- **SNS alert topic.** Receives alarm state transitions and routes notifications to subscribed operator email addresses.
- **Four CloudWatch alarms.** Each alarm uses a 300-second period, 1 evaluation period, and treats missing data as `notBreaching`:
  - **`rds-low-storage`.** Triggers when `AWS/RDS FreeStorageSpace` average drops below `4294967296` bytes (4 GiB).
  - **`ec2-low-cpu-credit`.** Triggers when `AWS/EC2 CPUCreditBalance` minimum drops below `20`.
  - **`asg-high-cpu`.** Triggers when `AWS/EC2 CPUUtilization` average exceeds `70%`.
  - **`alb-5xx`.** Triggers when `AWS/ApplicationELB HTTPCode_Target_5XX_Count` sum exceeds `5`.
- **CloudTrail.** A multi-region trail logs management events plus S3 data events (`Read`/`Write`) filtered to the `media` bucket `files/` prefix, includes global service events, enables log file integrity validation, and writes to a dedicated `logs` S3 bucket with a 30-to-90-day lifecycle expiration rule (90 days by default).

## 5. Architectural cost optimization

This architecture limits ongoing data-transfer, API, edge, and storage charges through five design decisions while keeping the primary hourly compute and networking drivers explicit.

| Optimization lever | Configuration | Cost impact |
| --- | --- | --- |
| `$0` S3 Gateway VPC Endpoint | Attached to both private application route tables (`private-app-rt-az1` and `private-app-rt-az2`) | Routes artifact pulls and `files/*` media uploads directly to S3, avoiding NAT Gateway per-GB data processing fees |
| 60-second `PutMetricData` batching | In-memory buffer in [`sample-app/backend/index.js`](../sample-app/backend/index.js) flushed every `60000` ms (`30000` ms floor) and on shutdown | Sends one CloudWatch `PutMetricData` API call per interval instead of one call per HTTP request |
| CloudFront `PriceClass_200` | Edge distribution price class excluding South America and Australia/New Zealand | Covers North America, Europe, Asia (`ap-southeast-1`), Middle East, and Africa without premium edge surcharges |
| S3 Bucket Keys | Enabled alongside SSE-S3 (`AES256`) on the `artifacts`, `frontend`, `media`, and `logs` buckets | Reduces per-object encryption request overhead as object volume grows |
| 90-day CloudTrail S3 lifecycle | `expire-cloudtrail-logs` rule on the `logs` bucket (`90` days default, `30` to `90` day range) | Bounds audit log storage growth automatically without manual pruning |

### Primary hourly cost drivers

- **Networking.** The primary NAT Gateway and Elastic IP (plus an optional secondary AZ2 NAT Gateway for full AZ independence) bill per hour and per GB processed.
- **Load balancing and compute.** The Application Load Balancer and `2` to `4` `t3.micro` EC2 Auto Scaling instances with encrypted `16` GiB gp3 EBS root volumes incur hourly compute and storage charges while running.
- **Database.** RDS MySQL 8.4 (`db.t3.micro`) in Multi-AZ mode with synchronous standby and `20` to `50` GiB gp3 storage incurs continuous instance and storage charges.
- **Edge and observability.** Active CloudFront data transfer, S3 storage and requests, CloudWatch alarms, and CloudTrail S3 data events scale with traffic and object volume.
