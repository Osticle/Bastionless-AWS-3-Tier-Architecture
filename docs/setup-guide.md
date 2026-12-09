# AWS Console Setup Guide

This guide walks through building the complete 3-tier architecture in the AWS Management Console across four non-destructive phases. Every phase builds directly on the resources created in the previous phase without deleting or recreating existing infrastructure.

See the [architecture guide](architecture.md) and [architecture diagram](images/architecture.png) for the design rationale behind each control.

## Prerequisites and naming conventions

Before starting, confirm these items on your workstation and AWS account:

- **AWS Region.** Set the Console region selector in the top navigation bar to **Asia Pacific (Singapore) `ap-southeast-1`** for every step, except Amazon CloudFront and IAM, which are global services.
- **Resource naming.** Use `bastionless-3tier` as the project prefix and pick a globally unique lowercase `<suffix>` (for example, `2026-lab01`) for S3 bucket names.
- **Local tools.** Install Node.js 20 and AWS CLI v2 locally so you can package [`sample-app/backend/`](../sample-app/backend/), build [`sample-app/frontend/`](../sample-app/frontend/), and upload static assets to Amazon S3.

| Phase | Core additions | Cost impact |
| --- | --- | --- |
| Phase 1 | VPC, 6 subnets, IGW, NAT Gateway, S3 Gateway Endpoint, chained Security Groups, private EC2 via SSM, encrypted Single-AZ RDS MySQL 8.4, schema import | NAT Gateway, EC2, RDS Single-AZ |
| Phase 2 | In-place RDS upgrade to Multi-AZ with 7-day backups and autoscaling, SSM `SecureString` secrets, artifacts S3 bucket, ALB, Target Group, Launch Template, ASG | Multi-AZ RDS, ALB, 2 to 4 EC2 nodes |
| Phase 3 | Private `frontend` and `media` S3 buckets, CloudFront OAC, SPA rewrite CloudFront Function, CloudFront distribution, `alb-sg` prefix list and `X-Origin-Verify` lockdown | CloudFront traffic, S3 storage |
| Phase 4 | CloudWatch custom metrics, SNS email topic, dashboard, 4 alarms, Multi-Region CloudTrail with `media` data events, IAM RBAC groups, `$0/hour` teardown | CloudWatch alarms, CloudTrail data events, S3 logs |

---

## Phase 1. Core 3-tier VPC, bastionless EC2, and encrypted RDS

Phase 1 establishes isolated networking across two Availability Zones, zero-SSH administrative access through AWS Systems Manager (SSM) Session Manager, and an encrypted MySQL 8.4 RDS instance ready for an in-place Multi-AZ upgrade in Phase 2.

### 1.1 Create the VPC and 6 subnets

1. Open the **VPC** console and select **Create VPC**.
2. Choose **VPC only**, set **Name tag** to `bastionless-3tier-vpc`, set **IPv4 CIDR block** to `10.0.0.0/16`, and choose **Create VPC**.
3. Select `bastionless-3tier-vpc`, open **Actions**, and choose **Edit VPC settings**. Confirm both **Enable DNS resolution** and **Enable DNS hostnames** are checked, then select **Save**.
4. Open **Subnets**, select **Create subnet**, choose `bastionless-3tier-vpc`, and create all 6 subnets in one batch using **Add new subnet**:

| Subnet name | Availability Zone | IPv4 CIDR block | Purpose |
| --- | --- | --- | --- |
| `bastionless-3tier-public-az1` | `ap-southeast-1a` | `10.0.1.0/24` | Public ALB and NAT Gateway |
| `bastionless-3tier-public-az2` | `ap-southeast-1b` | `10.0.2.0/24` | Public ALB |
| `bastionless-3tier-private-app-az1` | `ap-southeast-1a` | `10.0.11.0/24` | Private EC2 backend nodes |
| `bastionless-3tier-private-app-az2` | `ap-southeast-1b` | `10.0.12.0/24` | Private EC2 backend nodes |
| `bastionless-3tier-private-db-az1` | `ap-southeast-1a` | `10.0.21.0/24` | Isolated RDS primary or standby |
| `bastionless-3tier-private-db-az2` | `ap-southeast-1b` | `10.0.22.0/24` | Isolated RDS primary or standby |

5. Leave **Auto-assign public IPv4 address** disabled on all 6 subnets. EC2 instances never receive public IPs, and the Application Load Balancer manages its own public interfaces in the public subnets.

### 1.2 Create the Internet Gateway, NAT Gateway, Route Tables, and S3 Gateway Endpoint

1. In the **VPC** console, open **Internet gateways** and select **Create internet gateway**. Name it `bastionless-3tier-igw`, select **Create internet gateway**, then open **Actions** -> **Attach to VPC** and attach it to `bastionless-3tier-vpc`.
2. Open **NAT gateways** and select **Create NAT gateway**. Configure these fields:
   - **Name.** `bastionless-3tier-nat-gw`
   - **Subnet.** `bastionless-3tier-public-az1`
   - **Connectivity type.** `Public`
   - **Elastic IP allocation ID.** Choose **Allocate Elastic IP**
3. Select **Create NAT gateway** and wait for its status to reach **Available**. Using a single NAT Gateway in AZ1 cuts lab hourly costs in half while separate per-AZ route tables keep AZ2 ready for a second NAT Gateway without changing subnet associations.
4. Open **Route tables** and create four route tables inside `bastionless-3tier-vpc`:

| Route table name | Custom routes | Associated subnets |
| --- | --- | --- |
| `bastionless-3tier-public-rt` | `0.0.0.0/0` -> `bastionless-3tier-igw` | `bastionless-3tier-public-az1`, `bastionless-3tier-public-az2` |
| `bastionless-3tier-private-app-rt-az1` | `0.0.0.0/0` -> `bastionless-3tier-nat-gw` | `bastionless-3tier-private-app-az1` |
| `bastionless-3tier-private-app-rt-az2` | `0.0.0.0/0` -> `bastionless-3tier-nat-gw` | `bastionless-3tier-private-app-az2` |
| `bastionless-3tier-private-db-rt` | None (local `10.0.0.0/16` only) | `bastionless-3tier-private-db-az1`, `bastionless-3tier-private-db-az2` |

5. Open **Endpoints** in the **VPC** console and select **Create endpoint** to add the `$0` S3 Gateway VPC Endpoint:
   - **Name tag.** `bastionless-3tier-s3-endpoint`
   - **Service category.** `AWS services`
   - **Services.** Filter by `com.amazonaws.ap-southeast-1.s3` and select the row whose **Type** is `Gateway`
   - **VPC.** `bastionless-3tier-vpc`
   - **Route tables.** Select both `bastionless-3tier-private-app-rt-az1` and `bastionless-3tier-private-app-rt-az2`
   - **Policy.** `Full access`
6. Select **Create endpoint**. AWS automatically inserts a prefix-list route for S3 into both private application route tables so backend S3 downloads and uploads bypass the NAT Gateway.

### 1.3 Create chained Security Groups

Create the Security Groups from the database tier upward (or create all three empty first and add rules afterward) so each tier references the upstream Security Group ID.

1. In the **VPC** console, open **Security groups** and create `bastionless-3tier-alb-sg`, `bastionless-3tier-ec2-sg`, and `bastionless-3tier-rds-sg` in `bastionless-3tier-vpc`.
2. Configure the inbound and outbound rules for each group:

| Security Group | Inbound rules | Outbound rules |
| --- | --- | --- |
| `bastionless-3tier-alb-sg` | Type `HTTP` (TCP `80`), Source `0.0.0.0/0` (temporary for Phase 2 testing, replaced with CloudFront prefix list in Phase 3) | Type `Custom TCP`, Port `8000`, Destination `bastionless-3tier-ec2-sg` (remove default `0.0.0.0/0` egress) |
| `bastionless-3tier-ec2-sg` | Type `Custom TCP`, Port `8000`, Source `bastionless-3tier-alb-sg` (zero TCP `22` rules) | All traffic (`0.0.0.0/0`) for SSM, package updates via NAT, S3 Gateway Endpoint, and RDS |
| `bastionless-3tier-rds-sg` | Type `MYSQL/Aurora` (TCP `3306`), Source `bastionless-3tier-ec2-sg` | Remove the default outbound rule so zero egress rules remain (stateful inspection handles replies) |

### 1.4 Create the baseline IAM Role and launch the private EC2 instance

1. Open the **IAM** console, select **Roles**, and choose **Create role**.
2. Choose **AWS service**, select **EC2**, and click **Next**.
3. Search for and check `AmazonSSMManagedInstanceCore`, then click **Next**.
4. Set **Role name** to `bastionless-3tier-ec2-app-role` and select **Create role**.
5. Open the **EC2** console and select **Launch instance**:
   - **Name.** `bastionless-3tier-baseline-ec2`
   - **Application and OS Images (AMI).** `Amazon Linux 2023 AMI` (64-bit x86)
   - **Instance type.** `t3.micro`
   - **Key pair (login).** Select **Proceed without a key pair (Not recommended)**
   - **Network settings.** Edit and select VPC `bastionless-3tier-vpc`, Subnet `bastionless-3tier-private-app-az1`, Auto-assign public IP **Disable**, and **Select existing security group** `bastionless-3tier-ec2-sg`
   - **Configure storage.** Set root volume size to `16` GiB and type `gp3`. Expand **Advanced**, select the root volume, and set **Encrypted** to **Yes** (default `aws/ebs` KMS key)
   - **Advanced details.** Set **IAM instance profile** to `bastionless-3tier-ec2-app-role`, **Metadata accessible** to `Enabled`, **Metadata version** to `V2 only (token required)`, and **Metadata response hop limit** to `1`
6. Select **Launch instance** and wait 1 to 2 minutes for the SSM agent to register through the NAT Gateway.
7. Select `bastionless-3tier-baseline-ec2`, choose **Connect**, open the **Session Manager** tab, and click **Connect**. Confirm a browser shell opens with no SSH key and verify IMDSv2 enforcement:

```bash
curl -s -o /dev/null -w "%{http_code}\n" http://169.254.169.254/latest/meta-data/
```

The command returns `401`, confirming unauthenticated IMDSv1 requests are blocked.

### 1.5 Create the DB Subnet Group, MySQL 8.4 Parameter Group, and encrypted RDS instance

Encryption at rest must be enabled at RDS creation time because an unencrypted instance cannot be encrypted in-place later. Creating the RDS instance encrypted in Single-AZ mode keeps Phase 1 costs low while preparing for the in-place Multi-AZ upgrade in Phase 2.

1. Open the **RDS** console, select **Subnet groups**, and choose **Create DB subnet group**:
   - **Name.** `bastionless-3tier-db-subnet-group`
   - **Description.** `DB subnet group for RDS across 2 AZs`
   - **VPC.** `bastionless-3tier-vpc`
   - **Availability Zones.** `ap-southeast-1a` and `ap-southeast-1b`
   - **Subnets.** `10.0.21.0/24` and `10.0.22.0/24`
2. Open **Parameter groups** and select **Create parameter group**:
   - **Engine type.** `MySQL Community`
   - **Parameter group family.** `mysql8.4`
   - **Type.** `DB Parameter Group`
   - **Group name.** `bastionless-3tier-mysql84-params`
   - **Description.** `Enforce TLS transport for MySQL 8.4 RDS`
3. Open `bastionless-3tier-mysql84-params`, select **Edit**, search for `require_secure_transport`, set its value to `1`, and choose **Save changes**.
4. Open **Databases** and select **Create database**:
   - **Creation method.** `Standard create`
   - **Engine options.** `MySQL`, Engine Version `8.4.x` (latest MySQL 8.4 LTS release)
   - **Templates.** `Dev/Test` (then select **Single-AZ DB instance** under Availability and durability for Phase 1)
   - **DB instance identifier.** `bastionless-3tier-rds`
   - **Master username.** `admin`
   - **Credentials management.** `Self managed`, enter a strong master password and record it securely for Phase 2
   - **Instance configuration.** `Burstable classes`, `db.t3.micro`
   - **Storage.** `General Purpose SSD (gp3)`, `20` GiB allocated storage (leave autoscaling unchecked until Phase 2, or enable up to `50` GiB now)
   - **Connectivity.** VPC `bastionless-3tier-vpc`, DB subnet group `bastionless-3tier-db-subnet-group`, Public access `No`, Existing VPC security groups `bastionless-3tier-rds-sg` (remove `default`)
   - **Additional configuration.** Set **Initial database name** to `lostitems`, **DB parameter group** to `bastionless-3tier-mysql84-params`, verify **Enable encryption** is checked (`aws/rds` default KMS key), and set **Backup retention period** to `0 days` for Phase 1
5. Select **Create database**. Wait until status changes to **Available** and copy the **Endpoint** under **Connectivity & security**.

### 1.6 Import `schema.sql` over TLS from the private EC2 instance

1. Open an SSM Session Manager shell on `bastionless-3tier-baseline-ec2`, install the MariaDB client, and download the regional RDS CA bundle:

```bash
sudo dnf install -y mariadb105
sudo mkdir -p /etc/ssl/rds
sudo curl -fsSL https://truststore.pki.rds.amazonaws.com/ap-southeast-1/ap-southeast-1-bundle.pem \
  -o /etc/ssl/rds/ap-southeast-1-bundle.pem
sudo chmod 644 /etc/ssl/rds/ap-southeast-1-bundle.pem
```

2. Create `/tmp/schema.sql` matching [`sample-app/backend/database/schema.sql`](../sample-app/backend/database/schema.sql):

```bash
cat <<'SQL' > /tmp/schema.sql
CREATE DATABASE IF NOT EXISTS lostitems
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE lostitems;

CREATE TABLE IF NOT EXISTS items (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  name        VARCHAR(255) NOT NULL,
  email       VARCHAR(255) NOT NULL,
  phoneno     VARCHAR(50)  NOT NULL,
  title       VARCHAR(255) NOT NULL,
  description TEXT         NOT NULL,
  image       VARCHAR(255) DEFAULT NULL,
  created_at  TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

INSERT INTO items (name, email, phoneno, title, description, image) VALUES
  ('John Doe',   'john@example.com', '0901234567', 'Lost black wallet',  'Lost a black leather wallet near the library on Monday.', NULL),
  ('Jane Smith', 'jane@example.com', '0912345678', 'Found car keys',     'Found a set of car keys in the cafeteria.',               NULL);
SQL
```

3. Import the schema over a verified TLS connection (replace `<rds-endpoint>` with your RDS DNS endpoint):

```bash
mysql -h <rds-endpoint> -u admin -p --ssl-ca=/etc/ssl/rds/ap-southeast-1-bundle.pem < /tmp/schema.sql
```

4. Verify the table contents over TLS and confirm non-TLS connections fail:

```bash
mysql -h <rds-endpoint> -u admin -p --ssl-ca=/etc/ssl/rds/ap-southeast-1-bundle.pem -e "SELECT id, title FROM lostitems.items;"
mysql -h <rds-endpoint> -u admin -p --skip-ssl -e "SELECT 1;"
```

The second command must fail with `ERROR 3159 (HY000)` because `require_secure_transport` is `1`. Keep `bastionless-3tier-baseline-ec2` running only until the Auto Scaling Group in Phase 2 passes health checks.

---

## Phase 2. Multi-AZ high availability (in-place RDS modify, ALB, and ASG)

Phase 2 upgrades the Single-AZ database in-place to Multi-AZ, moves secrets into SSM Parameter Store, packages the backend release into S3, and deploys an Application Load Balancer with a 2-to-4-node Auto Scaling Group across both private application subnets.

### 2.1 Modify the existing RDS instance in-place for Multi-AZ, backups, and autoscaling

Do not delete or recreate `bastionless-3tier-rds`. All three changes apply in-place while preserving the `lostitems` database and endpoint DNS name.

1. Open the **RDS** console, select `bastionless-3tier-rds`, and choose **Modify**.
2. Under **Availability & durability**, select **Create a standby instance (recommended for production usage)**.
3. Expand **Storage**, check **Enable storage autoscaling**, and set **Maximum storage threshold** to `50` GiB.
4. Expand **Additional configuration**, set **Backup retention period** to `7 days`, set **Preferred backup window** to `18:00` for `0.5` hours UTC, and set **Maintenance window** to `Sun 19:00` for `1` hour UTC.
5. Scroll down, select **Continue**, choose **Apply immediately**, and click **Modify DB instance**.
6. Wait until status returns to **Available** and the **Multi-AZ** column reads **Yes**.

### 2.2 Store secrets in SSM Parameter Store and upload the backend package to S3

1. Open the **Systems Manager** console, choose **Parameter Store**, and select **Create parameter** twice to store both secrets using the default `aws/ssm` KMS key:

| Parameter name | Tier | Type | Value |
| --- | --- | --- | --- |
| `/bastionless-3tier/prod/db_password` | `Standard` | `SecureString` | Master password set for `bastionless-3tier-rds` |
| `/bastionless-3tier/prod/origin_verify_secret` | `Standard` | `SecureString` | Random secret string of at least 24 alphanumeric characters |

2. Open the **S3** console and select **Create bucket**:
   - **Bucket name.** `bastionless-3tier-artifacts-<suffix>`
   - **AWS Region.** `ap-southeast-1`
   - **Block Public Access.** Keep **Block all public access** checked
   - **Bucket Versioning.** `Enable`
   - **Default encryption.** `Server-side encryption with Amazon S3 managed keys (SSE-S3)` and **Bucket Key** `Enable`
3. On your local workstation, install production Node.js dependencies inside [`sample-app/backend/`](../sample-app/backend/), bundle the application, and upload `backend.tar.gz` to `s3://bastionless-3tier-artifacts-<suffix>/releases/backend.tar.gz`:

```bash
cd sample-app/backend
npm ci --omit=dev
tar -czf backend.tar.gz package.json package-lock.json index.js config.js node_modules
aws s3 cp backend.tar.gz s3://bastionless-3tier-artifacts-<suffix>/releases/backend.tar.gz --region ap-southeast-1
```

If you prefer the AWS Console for the upload step, create a `releases` folder inside `bastionless-3tier-artifacts-<suffix>` and upload `backend.tar.gz` there.

### 2.3 Update the EC2 IAM Role with least-privilege permissions

1. Open the **IAM** console, select **Policies**, and choose **Create policy**.
2. Switch to the **JSON** editor and paste this policy (replacing `<suffix>` and `<account-id>` with your bucket suffix and 12-digit AWS account ID):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadBackendArtifacts",
      "Effect": "Allow",
      "Action": ["s3:GetObject"],
      "Resource": ["arn:aws:s3:::bastionless-3tier-artifacts-<suffix>/releases/*"]
    },
    {
      "Sid": "ReadAppSsmParameters",
      "Effect": "Allow",
      "Action": ["ssm:GetParameter"],
      "Resource": ["arn:aws:ssm:ap-southeast-1:<account-id>:parameter/bastionless-3tier/prod/*"]
    },
    {
      "Sid": "PublishBackendCustomMetrics",
      "Effect": "Allow",
      "Action": ["cloudwatch:PutMetricData"],
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "cloudwatch:namespace": "Bastionless3Tier/API"
        }
      }
    }
  ]
}
```

3. Name the policy `bastionless-3tier-ec2-app-policy` and select **Create policy**.
4. Open **Roles**, select `bastionless-3tier-ec2-app-role`, choose **Add permissions** -> **Attach policies**, and attach `bastionless-3tier-ec2-app-policy`.

### 2.4 Create the Target Group and Application Load Balancer

1. Open the **EC2** console, choose **Target Groups**, and select **Create target group**:
   - **Target type.** `Instances`
   - **Target group name.** `bastionless-3tier-tg`
   - **Protocol and Port.** `HTTP`, `8000`
   - **VPC.** `bastionless-3tier-vpc`
   - **Health check protocol and path.** `HTTP`, `/health`
   - **Advanced health check settings.** Port `Traffic port`, Healthy threshold `2`, Unhealthy threshold `3`, Timeout `5` seconds, Interval `30` seconds, Success codes `200`
2. Click **Next**, skip manual target registration (the Auto Scaling Group registers instances automatically), and choose **Create target group**.
3. Open `bastionless-3tier-tg`, select the **Attributes** tab, click **Edit**, set **Deregistration delay** to `30` seconds, and save.
4. In the **EC2** console, open **Load Balancers**, select **Create load balancer**, and choose **Application Load Balancer**:
   - **Load balancer name.** `bastionless-3tier-alb`
   - **Scheme.** `Internet-facing`
   - **IP address type.** `IPv4`
   - **VPC.** `bastionless-3tier-vpc`
   - **Mappings.** Check both `ap-southeast-1a` (`bastionless-3tier-public-az1`) and `ap-southeast-1b` (`bastionless-3tier-public-az2`)
   - **Security groups.** Select `bastionless-3tier-alb-sg` and remove `default`
   - **Listeners and routing.** `HTTP` port `80` -> Forward to `bastionless-3tier-tg`
5. Select **Create load balancer** and copy the ALB **DNS name** once state becomes **Active**.

### 2.5 Create the Launch Template and Auto Scaling Group

1. In the **EC2** console, open **Launch Templates** and select **Create launch template**:
   - **Launch template name.** `bastionless-3tier-backend-lt`
   - **AMI.** `Amazon Linux 2023 AMI` (64-bit x86)
   - **Instance type.** `t3.micro`
   - **Key pair.** `Don't include in launch template`
   - **Network settings.** Leave Subnet as `Don't include in launch template` and select Security group `bastionless-3tier-ec2-sg`
   - **Storage (volumes).** `16` GiB `gp3`, Encrypted `Yes`
   - **Advanced details.** Set **IAM instance profile** to `bastionless-3tier-ec2-app-role`, **Metadata accessible** to `Enabled`, **Metadata version** to `V2 only (token required)`, and **Metadata response hop limit** to `1`
2. In **User data**, paste this script after replacing `<suffix>` and `<rds-endpoint>`:

```bash
#!/bin/bash
set -euo pipefail

dnf install -y nodejs20 mariadb105 tar gzip

mkdir -p /opt/bastionless-3tier-backend /etc/ssl/rds
aws s3 cp "s3://bastionless-3tier-artifacts-<suffix>/releases/backend.tar.gz" /tmp/backend.tar.gz --region "ap-southeast-1"
tar -xzf /tmp/backend.tar.gz -C /opt/bastionless-3tier-backend
rm -f /tmp/backend.tar.gz

curl -fsSL "https://truststore.pki.rds.amazonaws.com/ap-southeast-1/ap-southeast-1-bundle.pem" -o "/etc/ssl/rds/ap-southeast-1-bundle.pem"
chmod 644 "/etc/ssl/rds/ap-southeast-1-bundle.pem"

DB_PASSWORD=$(aws ssm get-parameter \
  --region "ap-southeast-1" \
  --name "/bastionless-3tier/prod/db_password" \
  --with-decryption \
  --query "Parameter.Value" \
  --output text)

install -m 600 /dev/null /etc/bastionless-3tier-backend.env
printf '%s\n' \
  "PORT=8000" \
  "DB_HOST=<rds-endpoint>" \
  "DB_PORT=3306" \
  "DB_USER=admin" \
  "DB_PASSWORD=$DB_PASSWORD" \
  "DB_NAME=lostitems" \
  "DB_SSL_CA=/etc/ssl/rds/ap-southeast-1-bundle.pem" \
  "CORS_ORIGINS=http://localhost:3000" \
  "S3_MEDIA_BUCKET=" \
  "AWS_REGION=ap-southeast-1" \
  "CW_METRICS_ENABLED=false" \
  "CW_NAMESPACE=Bastionless3Tier/API" \
  "CW_ENV=prod" \
  > /etc/bastionless-3tier-backend.env

cat <<'UNIT' > /etc/systemd/system/bastionless-3tier-backend.service
[Unit]
Description=bastionless-3tier Backend API
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/bastionless-3tier-backend
EnvironmentFile=/etc/bastionless-3tier-backend.env
ExecStart=/usr/bin/node-20 /opt/bastionless-3tier-backend/index.js
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now bastionless-3tier-backend.service
```

3. Select **Create launch template**.
4. Open **Auto Scaling Groups** in the **EC2** console and select **Create Auto Scaling group**:
   - **Auto Scaling group name.** `bastionless-3tier-asg`
   - **Launch template.** `bastionless-3tier-backend-lt` (`Latest`)
   - **Network.** VPC `bastionless-3tier-vpc`, Subnets `bastionless-3tier-private-app-az1` and `bastionless-3tier-private-app-az2`
   - **Load balancing.** **Attach to an existing load balancer** -> **Choose from your load balancer target groups** -> `bastionless-3tier-tg`
   - **Health checks.** Check **Turn on Elastic Load Balancing health checks** and set **Health check grace period** to `300` seconds
   - **Group size.** Desired capacity `2`, Min desired capacity `2`, Max desired capacity `4`
   - **Scaling.** Choose **Target tracking scaling policy**, Metric type `Average CPU utilization`, Target value `70`, Instance warmup `300` seconds
   - **Add tags.** Add `Name` = `bastionless-3tier-backend-node` (Tag new instances checked)
5. Select **Create Auto Scaling group**.

### 2.6 Verify ALB health checks and Multi-AZ RDS failover

1. Open **Target Groups** -> `bastionless-3tier-tg` -> **Targets** and wait until both AZ1 and AZ2 instances show **Healthy**.
2. Once both ASG targets are healthy, terminate `bastionless-3tier-baseline-ec2` in the **EC2** console so only ASG-managed instances remain running.
3. Verify both liveness and RDS TLS connectivity through the ALB DNS name:

```bash
curl -i http://<alb-dns-name>/health
curl -i http://<alb-dns-name>/health/db
```

Expect `HTTP/1.1 200 OK` with `{"status":"ok"}` from `/health` and `{"status":"ok","db":"up"}` from `/health/db`.
4. Open the **RDS** console, select `bastionless-3tier-rds`, choose **Actions** -> **Reboot**, check **Reboot with failover?**, and confirm.
5. Poll both endpoints during the 30 to 90 second failover window:
   - `/health/db` temporarily returns HTTP `503` (`{"status":"error","db":"down"}`) while RDS promotes the standby and updates DNS, then recovers automatically without restarting Node.js.
   - `/health` continues returning HTTP `200`, so the Target Group keeps both EC2 nodes healthy and the ASG does not terminate or replace healthy compute instances during database failover.

---

## Phase 3. Edge security and static frontend separation (S3 OAC + CloudFront)

Phase 3 separates the React static frontend and uploaded media into private S3 buckets behind Amazon CloudFront Origin Access Control (OAC) and locks the ALB down so direct public internet requests fail.

### 3.1 Create private S3 buckets for frontend and media

In the **S3** console (`ap-southeast-1`), create two buckets with **Block all public access** enabled and **SSE-S3 (`AES256`)** with **Bucket Key** enabled:

- `bastionless-3tier-frontend-<suffix>`
- `bastionless-3tier-media-<suffix>`

### 3.2 Update the EC2 IAM Role for media object access

1. Open the **IAM** console, choose **Policies**, select `bastionless-3tier-ec2-app-policy`, open the **Permissions** tab, and select **Edit**.
2. Switch to **JSON** and add the `ManageMediaUploads` statement to the `Statement` array:

```json
{
  "Sid": "ManageMediaUploads",
  "Effect": "Allow",
  "Action": [
    "s3:GetObject",
    "s3:PutObject",
    "s3:DeleteObject"
  ],
  "Resource": [
    "arn:aws:s3:::bastionless-3tier-media-<suffix>/files/*"
  ]
}
```

3. Select **Next** and **Save changes** (keep **Set this new version as the default** checked).

### 3.3 Build and upload the React frontend

Build [`sample-app/frontend/`](../sample-app/frontend/) with an empty `REACT_APP_API_URL` so the browser sends API requests to the same CloudFront HTTPS origin (`/item`, `/health`).

On Linux or macOS:

```bash
cd sample-app/frontend
npm ci
REACT_APP_API_URL="" npm run build
aws s3 sync build/ s3://bastionless-3tier-frontend-<suffix>/ --delete --region ap-southeast-1
```

On Windows PowerShell:

```powershell
cd sample-app/frontend
npm ci
$env:REACT_APP_API_URL = ""
npm run build
aws s3 sync build/ s3://bastionless-3tier-frontend-<suffix>/ --delete --region ap-southeast-1
```

Confirm `index.html` is at the root of `bastionless-3tier-frontend-<suffix>`, not inside a `build/` folder.

### 3.4 Create the CloudFront OAC and SPA rewrite CloudFront Function

1. Open the **CloudFront** console (global), select **Origin access** under **Security**, and choose **Create control setting**:
   - **Name.** `bastionless-3tier-cf-oac`
   - **Description.** `OAC for Frontend and Media S3 origins`
   - **Signing behavior.** `Sign requests (recommended)`
   - **Origin type.** `S3`
   - Select **Create** (CloudFront uses `sigv4` by default).
2. Open **Functions** in the **CloudFront** console and select **Create function**:
   - **Name.** `bastionless-3tier-spa-rewrite`
   - **Runtime.** `cloudfront-js-2.0`
   - **Description.** `Rewrite extensionless React Router paths to /index.html`
3. Under **Function code**, replace the template with:

```javascript
function handler(event) {
  var request = event.request;
  var uri = request.uri;

  // Rewrite extensionless React Router paths (/, /find, /post, /find/details/1) to /index.html.
  // Static asset requests with a file extension (.js, .css, .png, .ico, .json) pass through to S3.
  if (uri === "/" || !/\.[^/]+$/.test(uri)) {
    request.uri = "/index.html";
  }

  return request;
}
```

4. Click **Save changes**, open the **Publish** tab, and click **Publish function**.

### 3.5 Create the CloudFront distribution with 3 origins and 3 behaviors

1. In the **CloudFront** console, select **Distributions** and choose **Create distribution**.
2. Configure the first origin and default behavior:
   - **Origin domain.** `bastionless-3tier-frontend-<suffix>.s3.ap-southeast-1.amazonaws.com`
   - **Origin access.** `Origin access control settings (recommended)` and select `bastionless-3tier-cf-oac`
   - **Default cache behavior (`/*`).** Viewer protocol policy `Redirect HTTP to HTTPS`, Allowed HTTP methods `GET, HEAD`, Cache policy `CachingOptimized`
   - **Function associations.** Under **Viewer request**, choose `CloudFront Functions` and select `bastionless-3tier-spa-rewrite`
   - **Price class.** `Use North America, Europe, Asia, Middle East, and Africa` (`PriceClass_200`)
   - **Default root object.** `index.html`
   - Select **Create distribution** and copy the **Distribution ARN** and **Distribution domain name** (`https://<cloudfront-domain>`).
3. Open the new distribution, switch to the **Origins** tab, and create the remaining two origins:
   - **Media S3 origin.** Origin domain `bastionless-3tier-media-<suffix>.s3.ap-southeast-1.amazonaws.com`, Origin access `Origin access control settings (recommended)`, select `bastionless-3tier-cf-oac`.
   - **ALB origin.** Origin domain `<alb-dns-name>`, Protocol `HTTP only`, HTTP port `80`, add custom header `X-Origin-Verify` set to the exact secret stored in `/bastionless-3tier/prod/origin_verify_secret`.
4. Switch to the **Behaviors** tab and create three ordered cache behaviors (keeping `Default (*)` last):

| Precedence | Path pattern | Origin | Viewer protocol | Allowed HTTP methods | Cache policy | Origin request policy | Function association |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | `/files/*` | Media S3 | Redirect HTTP to HTTPS | `GET, HEAD` | `CachingOptimized` | None | None |
| 1 | `/item*` | ALB | Redirect HTTP to HTTPS | `GET, HEAD, OPTIONS, PUT, POST, PATCH, DELETE` | `CachingDisabled` | `AllViewerExceptHostHeader` | None |
| 2 | `/health*` | ALB | Redirect HTTP to HTTPS | `GET, HEAD, OPTIONS, PUT, POST, PATCH, DELETE` | `CachingDisabled` | `AllViewerExceptHostHeader` | None |
| 3 | `Default (*)` | Frontend S3 | Redirect HTTP to HTTPS | `GET, HEAD` | `CachingOptimized` | None | Viewer request -> `bastionless-3tier-spa-rewrite` |

### 3.6 Apply S3 OAC bucket policies

1. Open `bastionless-3tier-frontend-<suffix>` in the **S3** console -> **Permissions** -> **Bucket policy** -> **Edit**, and paste this policy (replacing `<cloudfront-distribution-arn>`):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowCloudFrontServicePrincipalReadOnly",
      "Effect": "Allow",
      "Principal": {
        "Service": "cloudfront.amazonaws.com"
      },
      "Action": "s3:GetObject",
      "Resource": "arn:aws:s3:::bastionless-3tier-frontend-<suffix>/*",
      "Condition": {
        "StringEquals": {
          "AWS:SourceArn": "<cloudfront-distribution-arn>"
        }
      }
    }
  ]
}
```

2. Open `bastionless-3tier-media-<suffix>` -> **Permissions** -> **Bucket policy** -> **Edit**, and paste this policy scoped to `files/*`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowCloudFrontServicePrincipalReadMedia",
      "Effect": "Allow",
      "Principal": {
        "Service": "cloudfront.amazonaws.com"
      },
      "Action": "s3:GetObject",
      "Resource": "arn:aws:s3:::bastionless-3tier-media-<suffix>/files/*",
      "Condition": {
        "StringEquals": {
          "AWS:SourceArn": "<cloudfront-distribution-arn>"
        }
      }
    }
  ]
}
```

### 3.7 Lock down `alb-sg` and add `X-Origin-Verify` ALB Listener Rules

1. Open the **VPC** console -> **Security groups** -> `bastionless-3tier-alb-sg` -> **Edit inbound rules**.
2. Delete the `0.0.0.0/0` rule on TCP `80`.
3. Add a rule for `HTTP` (TCP `80`) with Source set to the AWS-managed prefix list `com.amazonaws.global.cloudfront.origin-facing` (`pl-...`), then select **Save rules**.
4. Open the **EC2** console -> **Load Balancers** -> `bastionless-3tier-alb` -> **Listeners and rules** -> select the `HTTP:80` listener -> **Manage rules**:
   - Edit the **Default** rule to **Return fixed response** with status code `403`, content-type `text/plain`, and body `Forbidden: Direct ALB access is disabled`.
   - Select **Add rule** with priority `100`, condition **HTTP header** `X-Origin-Verify` matching your SSM secret value, and action **Forward to target group** `bastionless-3tier-tg`.

### 3.8 Update backend CORS and S3 media settings, then refresh ASG instances

1. Open the **EC2** console -> **Launch Templates** -> `bastionless-3tier-backend-lt` -> **Actions** -> **Modify template (Create new version)**.
2. In **User data**, update these three environment lines inside `/etc/bastionless-3tier-backend.env`:

```bash
  "CORS_ORIGINS=https://<cloudfront-domain>" \
  "S3_MEDIA_BUCKET=bastionless-3tier-media-<suffix>" \
  "CW_METRICS_ENABLED=true" \
```

3. Select **Create template version**. Open **Actions** -> **Set default version** and choose the newly created version (the ASG uses `Latest`, and updating the default keeps manual launches aligned).
4. Open **Auto Scaling Groups** -> `bastionless-3tier-asg` -> **Instance refresh** tab -> **Start instance refresh**. Keep the default rolling settings (minimum healthy percentage `50%` or `90%`) so instances replace cleanly without downtime.
5. Once the refresh finishes and CloudFront distribution status shows **Enabled** (Deployed), verify all edge flows:
   - Open `https://<cloudfront-domain>/` in a browser and reload `https://<cloudfront-domain>/find` directly to verify the SPA rewrite function serves `index.html`.
   - Submit a new Lost and Found item with an image upload, then confirm the image renders via `https://<cloudfront-domain>/files/...` and appears in `bastionless-3tier-media-<suffix>/files/`.
   - Confirm `curl -i https://<cloudfront-domain>/health/db` returns HTTP `200`, while `curl -i http://<alb-dns-name>/health` times out because `alb-sg` only accepts CloudFront prefix list IPs.

---

## Phase 4. Observability, auditing, IAM RBAC, and `$0/hour` teardown

Phase 4 completes operational visibility with batched custom API metrics, SNS email alerts, a CloudWatch dashboard, four alarms, Multi-Region CloudTrail auditing, scoped IAM RBAC groups, and an ordered teardown checklist to reduce hourly costs to `$0/hour` between study sessions.

### 4.1 Verify CloudWatch custom metrics (`Bastionless3Tier/API`)

With `CW_METRICS_ENABLED=true` (or `S3_MEDIA_BUCKET` set), [`sample-app/backend/index.js`](../sample-app/backend/index.js) buffers request metrics in memory and flushes one `PutMetricData` batch every 60 seconds and on `SIGTERM`/`SIGINT` shutdown.

1. Send a few `GET /item` and `POST /item` requests through `https://<cloudfront-domain>/`, wait 60 seconds, then open the **CloudWatch** console -> **All metrics**.
2. Open the custom namespace `Bastionless3Tier/API` -> `Environment` (`prod`) and confirm all 6 batched metrics appear:
   - `RequestCount` (`Count`)
   - `Error4xxCount` (`Count`)
   - `Error5xxCount` (`Count`)
   - `ItemWriteCount` (`Count`)
   - `DbErrorCount` (`Count`)
   - `ApiLatencyMs` (`Milliseconds` with `SampleCount`, `Sum`, `Minimum`, `Maximum`)

### 4.2 Create the SNS alert topic and email subscription

1. Open the **SNS** console -> **Topics** -> **Create topic**.
2. Choose **Standard**, set **Name** to `bastionless-3tier-alert-topic`, and select **Create topic**.
3. On the topic page, select **Create subscription**, set **Protocol** to `Email`, enter your email address under **Endpoint**, and click **Create subscription**.
4. Open the confirmation email from AWS Notifications and click **Confirm subscription**.

### 4.3 Create the CloudWatch Dashboard and 4 Alarms

1. Open the **CloudWatch** console -> **Dashboards** -> **Create dashboard**, name it `bastionless-3tier-dashboard`, and add four **Line** widgets:
   - **API Requests & Errors.** Metrics `RequestCount`, `Error4xxCount`, `Error5xxCount`, `ItemWriteCount`, and `DbErrorCount` under `Bastionless3Tier/API` (`Environment = prod`), statistic `Sum`, period `5 minutes`.
   - **API Latency (ms).** Metric `ApiLatencyMs` under `Bastionless3Tier/API` (`Environment = prod`), statistics `Average` and `p95`, period `5 minutes`.
   - **ASG CPU & Credit Balance.** Metrics `CPUUtilization` (`Average`) and `CPUCreditBalance` (`Minimum`, right Y-axis) under `AWS/EC2` -> `By Auto Scaling Group` (`bastionless-3tier-asg`).
   - **RDS CPU & Free Storage.** Metrics `CPUUtilization` (`Average`) and `FreeStorageSpace` (`Average`, right Y-axis) under `AWS/RDS` -> `Per-Database Metrics` (`bastionless-3tier-rds`).
2. Save the dashboard.
3. Open **Alarms** -> **All alarms** and select **Create alarm** for each of these four alarms, routing every alarm's **In alarm** notification to `bastionless-3tier-alert-topic` (`Period = 5 minutes`, `Datapoints to alarm = 1 out of 1`, **Missing data treatment** = `Treat missing data as good (not breaching)`):

| Alarm name | Namespace and metric | Dimensions | Statistic | Threshold condition |
| --- | --- | --- | --- | --- |
| `bastionless-3tier-api-5xx` | `Bastionless3Tier/API` -> `Error5xxCount` | `Environment = prod` | `Sum` | `Greater than 5` |
| `bastionless-3tier-api-latency-p95` | `Bastionless3Tier/API` -> `ApiLatencyMs` | `Environment = prod` | `p95` | `Greater than 1000` |
| `bastionless-3tier-alb-unhealthy-hosts` | `AWS/ApplicationELB` -> `UnHealthyHostCount` | `TargetGroup` (`bastionless-3tier-tg`) + `LoadBalancer` (`bastionless-3tier-alb`) | `Maximum` | `Greater/Equal >= 1` |
| `bastionless-3tier-rds-high-cpu` | `AWS/RDS` -> `CPUUtilization` | `DBInstanceIdentifier = bastionless-3tier-rds` | `Average` | `Greater than 70` |

### 4.4 Create the audit logs S3 bucket and Multi-Region CloudTrail

1. In the **S3** console (`ap-southeast-1`), create `bastionless-3tier-audit-logs-<suffix>` with **Block all public access** enabled and **SSE-S3 (`AES256`)** with **Bucket Key** enabled.
2. Open `bastionless-3tier-audit-logs-<suffix>`, go to the **Management** tab, and choose **Create lifecycle rule**:
   - **Lifecycle rule name.** `expire-cloudtrail-logs`
   - **Rule scope.** `Apply to all objects in the bucket`
   - **Lifecycle rule actions.** Check **Expire current versions of objects** and set **Days after object creation** to `90`
   - Select **Create rule**.
3. Open the **CloudTrail** console -> **Trails** -> **Create trail**:
   - **Trail name.** `bastionless-3tier-trail`
   - **Storage location.** Choose **Use existing S3 bucket** and select `bastionless-3tier-audit-logs-<suffix>` (CloudTrail adds the bucket policy allowing `cloudtrail.amazonaws.com` `GetBucketAcl` and `PutObject` scoped to `AWS:SourceArn`)
   - **Log file SSE-KMS encryption.** Uncheck (uses bucket SSE-S3 encryption)
   - **Additional settings.** Check **Log file validation** (`Enabled`) and click **Next**
   - **Management events.** Keep **Read** and **Write** checked
   - **Data events.** Check **Data events**, click **Add data event type** -> **S3**, choose **Custom** log selector template, select **Read** and **Write** under `Advanced event selectors`, and filter `resources.ARN` **starts with** `arn:aws:s3:::bastionless-3tier-media-<suffix>/files/`
   - Click **Next**, review settings (Multi-region trail is **Yes** by default), and select **Create trail**.

### 4.5 Create IAM RBAC groups with explicit billing denials

1. Open the **IAM** console -> **Policies** -> **Create policy** (`JSON`) and create `bastionless-3tier-deny-billing-policy`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "DenyBillingAndAccount",
      "Effect": "Deny",
      "Action": [
        "aws-portal:*",
        "billing:*",
        "ce:*",
        "cur:*",
        "account:*",
        "budgets:*"
      ],
      "Resource": "*"
    }
  ]
}
```

2. Create a second JSON policy named `bastionless-3tier-builder-scoped-policy` (replacing `<account-id>` with your AWS account ID):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ManageProjectIamRolesAndPolicies",
      "Effect": "Allow",
      "Action": [
        "iam:Get*",
        "iam:List*",
        "iam:CreateRole",
        "iam:CreatePolicy",
        "iam:CreatePolicyVersion",
        "iam:CreateInstanceProfile",
        "iam:AttachRolePolicy",
        "iam:AddRoleToInstanceProfile",
        "iam:TagRole",
        "iam:TagPolicy"
      ],
      "Resource": [
        "arn:aws:iam::<account-id>:role/bastionless-3tier-*",
        "arn:aws:iam::<account-id>:policy/bastionless-3tier-*",
        "arn:aws:iam::<account-id>:instance-profile/bastionless-3tier-*"
      ]
    },
    {
      "Sid": "PassProjectEc2Role",
      "Effect": "Allow",
      "Action": ["iam:PassRole"],
      "Resource": "arn:aws:iam::<account-id>:role/bastionless-3tier-*",
      "Condition": {
        "StringEquals": {
          "iam:PassedToService": "ec2.amazonaws.com"
        }
      }
    },
    {
      "Sid": "AllowAwsServiceLinkedRoles",
      "Effect": "Allow",
      "Action": ["iam:CreateServiceLinkedRole"],
      "Resource": [
        "arn:aws:iam::<account-id>:role/aws-service-role/rds.amazonaws.com/*",
        "arn:aws:iam::<account-id>:role/aws-service-role/autoscaling.amazonaws.com/*"
      ]
    },
    {
      "Sid": "DenyBillingAndAccount",
      "Effect": "Deny",
      "Action": [
        "aws-portal:*",
        "billing:*",
        "ce:*",
        "cur:*",
        "account:*",
        "budgets:*"
      ],
      "Resource": "*"
    }
  ]
}
```

3. Open **User groups** -> **Create group** and create both RBAC groups:

| Group name | Attached policies | Intended operator role |
| --- | --- | --- |
| `bastionless-3tier-builders` | `AmazonEC2FullAccess`, `AmazonRDSFullAccess`, `AmazonS3FullAccess`, `CloudFrontFullAccess`, `AmazonSSMFullAccess`, `CloudWatchFullAccess`, `AmazonSNSFullAccess`, `AWSCloudTrail_FullAccess`, `bastionless-3tier-builder-scoped-policy` | Deploy and operate `bastionless-3tier-*` infrastructure without Billing or Account access |
| `bastionless-3tier-auditors` | `ReadOnlyAccess`, `bastionless-3tier-deny-billing-policy` | Inspect architecture, CloudWatch metrics, and CloudTrail logs read-only without Billing or Account access |

4. Optionally create IAM users `bastionless-3tier-operator` (in `bastionless-3tier-builders`) and `bastionless-3tier-auditor` (in `bastionless-3tier-auditors`), sign in as each user, and confirm the **Billing and Cost Management** console denies access while infrastructure permissions match each group.

### 4.6 Ordered `$0/hour` teardown checklist between lab sessions

Resources fall into two billing categories once your testing session finishes:

- **`$0/hour` when left intact.** The VPC, 6 subnets, 4 route tables, Internet Gateway, S3 Gateway VPC Endpoint, Security Groups, IAM roles, IAM policies, IAM RBAC groups, SSM Standard `SecureString` parameters, CloudFront OAC, CloudFront Function, CloudWatch Dashboard, SNS topic, Launch Template, and empty S3 buckets incur zero hourly charges while idle.
- **Hourly or storage-billed resources.** Active EC2 instances and EBS volumes, the Application Load Balancer, the Multi-AZ RDS instance, the NAT Gateway and its Elastic IP, CloudWatch alarms (past free-tier allowance), CloudTrail S3 data events, and stored S3 objects or RDS snapshots continue billing while provisioned.

To return hourly compute, load balancing, database, and NAT charges to `$0/hour` without tearing down your VPC or IAM layout, delete resources in this exact dependency order:

1. **Delete the Auto Scaling Group (`bastionless-3tier-asg`).** Open **EC2** -> **Auto Scaling Groups** -> select `bastionless-3tier-asg` -> **Delete**. Wait until both EC2 instances show **Terminated** and their encrypted 16 GiB EBS volumes disappear.
2. **Delete the ALB and Target Group.** Open **Load Balancers** -> delete `bastionless-3tier-alb` -> open **Target Groups** -> delete `bastionless-3tier-tg`.
3. **Delete the RDS instance (`bastionless-3tier-rds`).** Open **RDS** -> **Databases** -> select `bastionless-3tier-rds` -> **Actions** -> **Delete**. Uncheck **Create final snapshot** and **Retain automated backups** for `$0` lab cleanup (or keep a snapshot if you accept small S3 snapshot storage charges to restore data later).
4. **Delete the NAT Gateway and release the Elastic IP.** Open **VPC** -> **NAT gateways** -> delete `bastionless-3tier-nat-gw` and wait until status becomes **Deleted**. Open **Elastic IPs**, select the allocated IP (`bastionless-3tier-eip`), and choose **Actions** -> **Release Elastic IP addresses** (unassociated Elastic IPs incur an hourly charge).
5. **Stop CloudTrail and remove alarms.** Open **CloudTrail** -> **Trails** -> delete `bastionless-3tier-trail` (or stop logging) and delete the 4 CloudWatch alarms if you do not want alarm or data-event charges between sessions.
6. **Disable or delete CloudFront (optional).** If you want zero edge requests while idle, open **CloudFront** -> select the distribution -> **Disable**, wait for deployment, then **Delete**. Your OAC and `bastionless-3tier-spa-rewrite` function remain saved at `$0`.
7. **Empty S3 buckets (optional).** Open `bastionless-3tier-artifacts-<suffix>`, `bastionless-3tier-frontend-<suffix>`, `bastionless-3tier-media-<suffix>`, and `bastionless-3tier-audit-logs-<suffix>` and choose **Empty** (and **Delete** if you want to remove the buckets completely) so stored objects incur `$0`.
