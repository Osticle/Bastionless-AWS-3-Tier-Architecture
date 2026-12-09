# Bastionless AWS 3-Tier Architecture

A production-oriented 3-tier AWS Solutions Architecture demonstrating private network isolation across two Availability Zones, zero-SSH operations through AWS Systems Manager (SSM) Session Manager, and edge-to-origin protection with Amazon CloudFront Origin Access Control (OAC) and `X-Origin-Verify`.

Public SSH access and bastion hosts widen the attack surface, leave static keys on disk, and add idle compute cost. Exposing an Application Load Balancer (ALB) directly to the internet also lets callers bypass CloudFront TLS, caching, and origin controls. This design removes SSH keys and public IPs from application instances, restricts the ALB to CloudFront origin traffic plus a shared secret header, and isolates MySQL 8.4 in database subnets with no internet route.

The [`sample-app/`](sample-app/) directory holds a 3-tier React 18, Node.js, and MySQL reference workload used to verify health probes, RDS TLS connections, S3 media uploads, and batched CloudWatch custom metrics.

## Architecture diagram

![AWS 3-Tier Architecture](docs/images/architecture.png)

```mermaid
flowchart TB
    User["HTTPS Client"] --> CF["Amazon CloudFront"]
    CF -->|"Default /* (SPA rewrite function)"| S3Web["S3 Frontend Bucket (OAC)"]
    CF -->|"/files/* (OAC SigV4)"| S3Media["S3 Media Bucket (OAC)"]
    CF -->|"/item* and /health* (X-Origin-Verify)"| ALB["Application Load Balancer (Public Subnets)"]

    subgraph VPC["VPC 10.0.0.0/16 (ap-southeast-1a and ap-southeast-1b)"]
        ALB -->|"TCP 8000 (alb_sg -> ec2_sg)"| ASG["EC2 Auto Scaling Group (Private App Subnets)"]
        ASG -->|"TCP 3306 + TLS (ec2_sg -> rds_sg)"| RDS["RDS MySQL 8.4 Multi-AZ (Private DB Subnets)"]
        ASG -->|"Gateway Endpoint ($0)"| S3Media
        ASG -->|"HTTPS via NAT Gateway"| SSM["SSM Session Manager and Parameter Store"]
        ASG -->|"PutMetricData (60s batch)"| CW["CloudWatch Metrics, Alarms, and SNS"]
    end
```

## Design decisions and trade-offs

| Decision | Chosen approach | Alternative | Trade-off |
| --- | --- | --- | --- |
| Administrative shell access | AWS SSM Session Manager with the `AmazonSSMManagedInstanceCore` policy and no EC2 key pair assigned | Bastion host on TCP 22 | Removes SSH keys and port 22 exposure, but requires outbound HTTPS via NAT Gateway or VPC endpoints for the SSM agent |
| Edge-to-origin protection | CloudFront OAC for S3 plus `com.amazonaws.global.cloudfront.origin-facing` prefix list and `X-Origin-Verify` header on ALB | Direct public ALB and public S3 website hosting | Prevents S3 exposure and direct ALB bypass with HTTP 403, at the cost of storing and rotating the shared secret in SSM Parameter Store |
| Health check separation | ALB polls shallow `/health` while `/health/db` tests `SELECT 1` over RDS TLS | Single `/health` endpoint tied to database queries | Stops the ASG from terminating healthy EC2 nodes during RDS failover, while keeping DB readiness observable |
| NAT Gateway topology | Split per-AZ private app route tables (one primary NAT Gateway in lab mode, dual-AZ NAT Gateways for production HA) | Always-on dual NAT Gateways | Cuts lab NAT hourly charges in half by sharing one NAT Gateway across AZs, while keeping separate per-AZ route tables ready for an AZ-independent second NAT Gateway |
| S3 traffic path | `$0` Gateway S3 VPC Endpoint attached to both private app route tables | Routing S3 calls through NAT Gateway | Avoids NAT data processing fees for artifact downloads and media uploads |
| Custom API metrics | In-memory buffer flushed every 60s and on `SIGTERM` via `PutMetricData` | Calling CloudWatch on every HTTP request | Keeps `PutMetricData` API cost predictable under load, with up to 60s of metric reporting lag |
| Database durability | RDS MySQL 8.4 `db.t3.micro` Multi-AZ with KMS storage encryption and MySQL parameter group TLS enforcement (`require_secure_transport` enabled) | Single-AZ unencrypted RDS | Protects data in transit and at rest and survives AZ outages, at higher hourly cost when active |

## AWS services and tech stack

| Layer | Services and technologies |
| --- | --- |
| Edge and CDN | Amazon CloudFront, Origin Access Control (SigV4), CloudFront Function (`cloudfront-js-2.0`, Price Class 200) |
| Networking | Amazon VPC (`10.0.0.0/16`, 6 subnets across 2 AZs), Internet Gateway, NAT Gateway, S3 Gateway VPC Endpoint, Chained Security Groups |
| Compute and scaling | Amazon EC2 (`t3.micro`, Amazon Linux 2023, IMDSv2 required, encrypted 16 GiB gp3 EBS), Application Load Balancer, Auto Scaling Group (2 to 4 instances) |
| Database | Amazon RDS for MySQL 8.4 (`db.t3.micro`, Multi-AZ, 20 to 50 GiB gp3 autoscaling, 7-day backups, MySQL parameter group TLS enforcement) |
| Object storage | Amazon S3 (`artifacts` with versioning, `frontend`, `media`, `logs` with AES256 encryption, Bucket Keys, and Block Public Access) |
| Security and secrets | AWS IAM (scoped EC2 instance profile, `builders` and `auditors` RBAC groups with billing denials), AWS SSM Parameter Store (`SecureString` via KMS) |
| Observability and audit | Amazon CloudWatch (6 batched custom metrics under `Bastionless3Tier/API`, 4 alarms, dashboard), Amazon SNS, AWS CloudTrail (multi-region, 90-day S3 lifecycle) |
| Reference workload | React 18.2, Material UI 5, Express 4.18, Node.js 20, `mysql2` 3.11, AWS SDK v3 (`@aws-sdk/client-s3`, `@aws-sdk/client-cloudwatch`) |

## Repository structure

```text
bastionless-aws-3tier/
├── LICENSE
├── README.md
├── docs/
│   ├── architecture.md
│   ├── setup-guide.md
│   └── images/
│       └── architecture.png
├── sample-app/
│   ├── backend/
│   │   ├── .env.example
│   │   ├── config.js
│   │   ├── database/
│   │   │   └── schema.sql
│   │   ├── index.js
│   │   ├── package-lock.json
│   │   └── package.json
│   └── frontend/
│       ├── .env.example
│       ├── package-lock.json
│       ├── package.json
│       ├── public/
│       └── src/
└── terraform/
    ├── d1/
    └── d2/
```

## Architectural cost optimization

Five architectural choices keep ongoing data-transfer, API, edge, and storage costs predictable under traffic:

- **`$0` S3 Gateway VPC Endpoint.** Attached to both private application route tables (`private-app-rt-az1` and `private-app-rt-az2`), so EC2 artifact pulls from `releases/*` and media uploads to `files/*` bypass the NAT Gateway and avoid NAT data-processing fees.
- **60-second in-memory metric batching.** [`sample-app/backend/index.js`](sample-app/backend/index.js) aggregates six custom API metrics in memory and sends one CloudWatch `PutMetricData` call every `CW_FLUSH_INTERVAL_MS` (`60000` ms by default, `30000` ms floor) instead of calling CloudWatch on every HTTP request.
- **CloudFront `PriceClass_200`.** Includes North America, Europe, Asia (including `ap-southeast-1`), Middle East, and Africa edge locations while excluding higher-cost South America and Australia/New Zealand edge tiers.
- **S3 Bucket Keys.** Enabled alongside SSE-S3 (`AES256`) on the `artifacts`, `frontend`, `media`, and `logs` buckets to reduce per-object encryption request overhead.
- **90-day CloudTrail S3 lifecycle expiration.** Expires audit log objects after `90` days via the `expire-cloudtrail-logs` rule so log storage stays bounded.

Note: The `terraform/` directory only holds helper scripts used for lab provisioning and cleanup; the architecture itself was designed and built in the AWS Console.

## Reference workload (`sample-app/`)

The `sample-app/` directory contains a 3-tier Lost and Found web application used to validate the infrastructure end to end:

- **Backend (`sample-app/backend/`).** Express API exposing `/health` (shallow ALB liveness check), `/health/db` (live `SELECT 1` check over TLS), `/item`, and `/item/:id`. It uploads images to S3 under `files/` when `S3_MEDIA_BUCKET` is set (falling back to local `./files` otherwise) and batches 6 CloudWatch custom metrics every 60 seconds.
- **Frontend (`sample-app/frontend/`).** React 18 SPA built with Material UI and React Router, served from S3 behind CloudFront with extensionless routes rewritten to `/index.html`.

To run the reference workload locally:

1. Import [`sample-app/backend/database/schema.sql`](sample-app/backend/database/schema.sql) into a local MySQL instance.
2. Copy [`sample-app/backend/.env.example`](sample-app/backend/.env.example) to `sample-app/backend/.env`, set your local MySQL credentials, then run `npm install` and `npm start` inside `sample-app/backend/`.
3. Copy [`sample-app/frontend/.env.example`](sample-app/frontend/.env.example) to `sample-app/frontend/.env`, then run `npm install` and `npm start` inside `sample-app/frontend/`.

The `sample-app/` reference workload is adapted from `arjuncvinod/Lost-And-Found` under the MIT License; see [`LICENSE`](LICENSE).

## What I learned

Working through this build from a single-AZ baseline up to a multi-AZ setup changed how I think about a few common AWS patterns:

- **Separate process liveness from database health in ALB probes.** My first instinct was to point the Target Group at `/health/db` so the load balancer would know if MySQL went down. In practice, that backfires during a Multi-AZ RDS failover because the ALB marks healthy EC2 instances as unhealthy and the Auto Scaling Group starts replacing them right when traffic needs stability. Keeping `/health` shallow and leaving `/health/db` for manual checks avoids that cascade.
- **Putting CloudFront in front of an ALB does not automatically lock down the origin.** An internet-facing ALB still exposes a public DNS endpoint that anyone can hit directly. Injecting a shared `X-Origin-Verify` secret header from CloudFront and dropping requests at the ALB listener when that header is missing closes the bypass without needing private-link complexity.
- **Same-origin proxying saves a lot of CORS and TLS headaches.** Instead of managing an ACM certificate on the ALB for a separate API subdomain, CloudFront serves the React SPA from S3 and forwards `/item*` and `/health*` to the ALB over HTTP. The browser only ever talks HTTPS to one origin, and the frontend builds with an empty `REACT_APP_API_URL`.
- **S3 static hosting for an SPA breaks on page reloads unless you rewrite routes at the edge.** Returning `index.html` on 403/404 works as a fallback, but rewriting extensionless paths to `/index.html` in a CloudFront viewer-request function handles React Router URLs cleanly while keeping both S3 buckets private behind Origin Access Control (OAC).

## Useful topics covered in this repo

If you are studying AWS Solutions Architect patterns or building a similar 3-tier lab, you can use this repository as a reference for:

- **Multi-AZ 3-tier VPC design.** Public subnets for the ALB and NAT Gateways, private app subnets for EC2 Auto Scaling, and isolated database subnets for RDS.
- **Bastionless compute access.** Connecting to private EC2 instances through AWS Systems Manager (SSM) Session Manager with port 22 closed and zero SSH keys.
- **Defense-in-depth networking and secrets.** Security Group chaining across tiers, IMDSv2 enforcement, RDS TLS verification via the regional CA bundle, and AWS-managed KMS encryption for RDS and SSM `SecureString` parameters.
- **Cost-conscious observability.** Buffering 6 custom metrics in Node.js for 60 seconds before calling CloudWatch `PutMetricData`, plus CloudWatch Alarms, SNS notifications, and CloudTrail data event logging.

## Architecture guide

Read [`docs/architecture.md`](docs/architecture.md) for the Phase 1 baseline to Production Multi-AZ progression, Multi-AZ failover behavior, defense-in-depth controls, CloudWatch and CloudTrail observability setup, and architectural cost optimization. Follow [`docs/setup-guide.md`](docs/setup-guide.md) for the 4-phase AWS Management Console setup walkthrough.
