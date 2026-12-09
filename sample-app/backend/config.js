import fs from "fs";

export const PORT = process.env.PORT || 8000;

export const S3_MEDIA_BUCKET = process.env.S3_MEDIA_BUCKET || "";
export const AWS_REGION = process.env.AWS_REGION || "ap-southeast-1";

export const CW_METRICS_ENABLED = process.env.CW_METRICS_ENABLED
  ? process.env.CW_METRICS_ENABLED === "true"
  : Boolean(S3_MEDIA_BUCKET);
export const CW_NAMESPACE = process.env.CW_NAMESPACE || "Bastionless3Tier/API";
export const CW_ENV = process.env.CW_ENV || "prod";
export const CW_FLUSH_INTERVAL_MS = Math.max(
  30000,
  Number(process.env.CW_FLUSH_INTERVAL_MS) || 60000
);

export const CORS_ORIGINS = (
  process.env.CORS_ORIGINS || "http://localhost:3000"
)
  .split(",")
  .map((origin) => origin.trim())
  .filter(Boolean);

// ===== MySQL (relational SQL database) =====
// Local dev uses the defaults below.
// When deploying on AWS (RDS or MySQL on EC2), set these env vars instead, e.g.:
//   $env:DB_HOST="mydb.xxxxx.ap-southeast-1.rds.amazonaws.com"
//   $env:DB_USER="admin"
//   $env:DB_PASSWORD="yourpassword"
//   $env:DB_NAME="lostitems"
//   $env:DB_SSL_CA="/etc/ssl/rds/ap-southeast-1-bundle.pem"
export const dbConfig = {
  host: process.env.DB_HOST || "localhost",
  port: Number(process.env.DB_PORT) || 3306,
  user: process.env.DB_USER || "root",
  password: process.env.DB_PASSWORD || "",
  database: process.env.DB_NAME || "lostitems",
  ssl: process.env.DB_SSL_CA
    ? {
        ca: fs.readFileSync(process.env.DB_SSL_CA, "utf8"),
        rejectUnauthorized: true,
      }
    : undefined,
};
