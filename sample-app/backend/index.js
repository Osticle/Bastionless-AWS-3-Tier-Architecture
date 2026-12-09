import express from "express";
import mysql from "mysql2/promise";
import cors from "cors";
import {
  PORT,
  dbConfig,
  CORS_ORIGINS,
  S3_MEDIA_BUCKET,
  AWS_REGION,
  CW_METRICS_ENABLED,
  CW_NAMESPACE,
  CW_ENV,
  CW_FLUSH_INTERVAL_MS,
} from "./config.js";
import { createRequire } from "module";
import fs from "fs";
import path from "path";
import {
  S3Client,
  PutObjectCommand,
  DeleteObjectCommand,
} from "@aws-sdk/client-s3";
import {
  CloudWatchClient,
  PutMetricDataCommand,
} from "@aws-sdk/client-cloudwatch";
const require = createRequire(import.meta.url); // to require require for multer
const multer = require("multer");

const app = express();
app.set("trust proxy", 1);

const cw = CW_METRICS_ENABLED ? new CloudWatchClient({ region: AWS_REGION }) : null;
const cwDimensions = [{ Name: "Environment", Value: CW_ENV }];

const createEmptyMetrics = () => ({
  requestCount: 0,
  error4xxCount: 0,
  error5xxCount: 0,
  itemWriteCount: 0,
  dbErrorCount: 0,
  latencySampleCount: 0,
  latencySumMs: 0,
  latencyMinMs: Infinity,
  latencyMaxMs: 0,
});

let metricsBuffer = createEmptyMetrics();

// mysql2 errors can have an empty .message; include .code and .sqlMessage too
const errText = (error) =>
  [error.code, error.sqlMessage || error.message].filter(Boolean).join(" - ") ||
  String(error);

export const buildMetricData = (snapshot, timestamp = new Date()) => {
  const metricData = [
    {
      MetricName: "RequestCount",
      Dimensions: cwDimensions,
      Timestamp: timestamp,
      Unit: "Count",
      Value: snapshot.requestCount,
    },
    {
      MetricName: "Error4xxCount",
      Dimensions: cwDimensions,
      Timestamp: timestamp,
      Unit: "Count",
      Value: snapshot.error4xxCount,
    },
    {
      MetricName: "Error5xxCount",
      Dimensions: cwDimensions,
      Timestamp: timestamp,
      Unit: "Count",
      Value: snapshot.error5xxCount,
    },
    {
      MetricName: "ItemWriteCount",
      Dimensions: cwDimensions,
      Timestamp: timestamp,
      Unit: "Count",
      Value: snapshot.itemWriteCount,
    },
    {
      MetricName: "DbErrorCount",
      Dimensions: cwDimensions,
      Timestamp: timestamp,
      Unit: "Count",
      Value: snapshot.dbErrorCount,
    },
  ];

  if (snapshot.latencySampleCount > 0) {
    metricData.push({
      MetricName: "ApiLatencyMs",
      Dimensions: cwDimensions,
      Timestamp: timestamp,
      Unit: "Milliseconds",
      StatisticValues: {
        SampleCount: snapshot.latencySampleCount,
        Sum: snapshot.latencySumMs,
        Minimum: snapshot.latencyMinMs,
        Maximum: snapshot.latencyMaxMs,
      },
    });
  }

  return metricData;
};

export const flushMetrics = async () => {
  const snapshot = metricsBuffer;
  metricsBuffer = createEmptyMetrics();
  if (!cw) {
    return;
  }
  const metricData = buildMetricData(snapshot);
  try {
    await cw.send(
      new PutMetricDataCommand({
        Namespace: CW_NAMESPACE,
        MetricData: metricData,
      })
    );
  } catch (error) {
    console.error("CloudWatch PutMetricData failed:", errText(error));
  }
};

app.use((req, res, next) => {
  const startNs = process.hrtime.bigint();
  res.on("finish", () => {
    const durationMs = Number(process.hrtime.bigint() - startNs) / 1e6;
    metricsBuffer.requestCount += 1;
    if (res.statusCode >= 400 && res.statusCode < 500) {
      metricsBuffer.error4xxCount += 1;
    } else if (res.statusCode >= 500) {
      metricsBuffer.error5xxCount += 1;
    }
    metricsBuffer.latencySampleCount += 1;
    metricsBuffer.latencySumMs += durationMs;
    if (durationMs < metricsBuffer.latencyMinMs) {
      metricsBuffer.latencyMinMs = durationMs;
    }
    if (durationMs > metricsBuffer.latencyMaxMs) {
      metricsBuffer.latencyMaxMs = durationMs;
    }
  });
  next();
});

app.use(express.json());
app.use(
  cors({
    origin: CORS_ORIGINS,
    methods: ["GET", "POST", "DELETE", "OPTIONS"],
  })
);

const s3 = S3_MEDIA_BUCKET ? new S3Client({ region: AWS_REGION }) : null;

if (!S3_MEDIA_BUCKET) {
  // Local fallback only when S3_MEDIA_BUCKET is unset
  fs.mkdirSync("./files", { recursive: true });
  app.use("/files", express.static("files"));
}

// Shallow liveness probe for ALB target group (never queries MySQL)
app.get("/health", (req, res) => {
  return res.status(200).json({ status: "ok" });
});

app.get("/health/db", async (req, res) => {
  try {
    await query("SELECT 1");
    return res.status(200).json({ status: "ok", db: "up" });
  } catch {
    return res.status(503).json({ status: "error", db: "down" });
  }
});

// ============================== MySQL pool ==============================
// Connects lazily so no server restart is needed when the DB comes up later.
const pool = mysql.createPool({
  ...dbConfig,
  waitForConnections: true,
  connectionLimit: 10,
});

const query = async (sql, params = []) => {
  try {
    const [rows] = await pool.query(sql, params);
    return rows;
  } catch (error) {
    metricsBuffer.dbErrorCount += 1;
    throw error;
  }
};

// Columns returned by the API. `id` is aliased as `_id` so the React
// frontend keeps working exactly like it did with MongoDB.
const itemColumns =
  "id AS _id, name, email, phoneno, title, description, image, created_at, updated_at";

// Log DB connectivity on startup (same spirit as the old mongoose.connect)
(async () => {
  try {
    await query("SELECT 1");
    console.log("Connected to MySQL database");
  } catch (error) {
    console.error("MySQL connection failed:", errText(error));
  }
})();

// ============================== multer ==============================================

const upload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 5 * 1024 * 1024 },
  fileFilter: (req, file, cb) => {
    if (file.mimetype && file.mimetype.startsWith("image/")) {
      return cb(null, true);
    }
    return cb(new Error("Only image uploads are allowed"));
  },
});

const buildImageFilename = (originalname = "upload") => {
  const ext = path
    .extname(path.basename(originalname))
    .replace(/[^a-zA-Z0-9.]/g, "")
    .slice(0, 16);
  const stem =
    path
      .basename(originalname, path.extname(originalname))
      .replace(/[^a-zA-Z0-9_-]/g, "_")
      .replace(/^_+|_+$/g, "") || "image";
  const prefix = `${Date.now()}-`;
  const maxStemLen = Math.max(1, 255 - prefix.length - ext.length);
  return `${prefix}${stem.slice(0, maxStemLen)}${ext}`;
};

// ============================== get =================================

app.get("/item", async (req, res) => {
  try {
    const items = await query(`SELECT ${itemColumns} FROM items ORDER BY id ASC`);
    return res.status(200).json({
      count: items.length,
      data: items,
    });
  } catch (error) {
    res.status(500).send({ message: errText(error) });
  }
});

// ===============================post===================================

app.post("/item", upload.single("file"), async (req, res) => {
  let uploadedS3Key = null;
  let localFilePath = null;
  try {
    if (
      !req.body.name ||
      !req.body.email ||
      !req.body.phoneno ||
      !req.body.title ||
      !req.body.description
    ) {
      return res.status(400).send({ message: "all fields sent" });
    }

    // image is optional; no file uploaded means image = NULL
    let image = null;
    if (req.file) {
      image = buildImageFilename(req.file.originalname);
      if (s3) {
        const key = `files/${image}`;
        await s3.send(
          new PutObjectCommand({
            Bucket: S3_MEDIA_BUCKET,
            Key: key,
            Body: req.file.buffer,
            ContentType: req.file.mimetype,
          })
        );
        uploadedS3Key = key;
      } else {
        localFilePath = path.join("./files", image);
        await fs.promises.writeFile(localFilePath, req.file.buffer);
      }
    }

    const result = await query(
      "INSERT INTO items (name, email, phoneno, title, description, image) VALUES (?, ?, ?, ?, ?, ?)",
      [
        req.body.name,
        req.body.email,
        req.body.phoneno,
        req.body.title,
        req.body.description,
        image,
      ]
    );

    // return the created item (same as Mongo's Item.create() used to)
    const [item] = await query(`SELECT ${itemColumns} FROM items WHERE id = ?`, [
      result.insertId,
    ]);
    metricsBuffer.itemWriteCount += 1;
    return res.status(200).send(item);
  } catch (error) {
    if (s3 && uploadedS3Key) {
      await s3
        .send(
          new DeleteObjectCommand({
            Bucket: S3_MEDIA_BUCKET,
            Key: uploadedS3Key,
          })
        )
        .catch((cleanupErr) =>
          console.error("S3 rollback failed:", errText(cleanupErr))
        );
    } else if (localFilePath) {
      await fs.promises.unlink(localFilePath).catch(() => {});
    }
    console.log(error);
    return res.status(500).send("error");
  }
});

// ================================-get id ==============================

app.get("/item/:id", async (req, res) => {
  try {
    const id = req.params.id;
    const rows = await query(`SELECT ${itemColumns} FROM items WHERE id = ?`, [id]);
    const item = rows[0] || null;
    return res.status(200).json(item);
  } catch (error) {
    res.status(500).send({ message: errText(error) });
  }
});

// =================================-delete =============================

app.delete("/item/:id", async (req, res) => {
  try {
    const id = req.params.id;
    const rows = await query("SELECT image FROM items WHERE id = ?", [id]);
    if (rows.length === 0) {
      return res.status(404).send({ message: "Item not found" });
    }

    const image = rows[0].image;
    await query("DELETE FROM items WHERE id = ?", [id]);

    if (s3 && image) {
      await s3.send(
        new DeleteObjectCommand({
          Bucket: S3_MEDIA_BUCKET,
          Key: `files/${image}`,
        })
      );
    } else if (!s3 && image) {
      await fs.promises
        .unlink(path.join("./files", path.basename(image)))
        .catch(() => {});
    }

    metricsBuffer.itemWriteCount += 1;
    return res.status(200).send({ message: "Item deleted" });
  } catch (error) {
    console.log(errText(error));
    return res.status(500).send({ message: errText(error) });
  }
});

app.use((err, req, res, next) => {
  if (
    err instanceof multer.MulterError ||
    err?.message === "Only image uploads are allowed"
  ) {
    return res.status(400).send({ message: err.message });
  }
  return next(err);
});

const server = app.listen(PORT, () => {
  console.log(`server started at port ${PORT}`);
});

let flushTimer = null;
if (cw) {
  flushTimer = setInterval(() => {
    void flushMetrics();
  }, CW_FLUSH_INTERVAL_MS);
  flushTimer.unref();
}

let shuttingDown = false;
const shutdown = async () => {
  if (shuttingDown) {
    return;
  }
  shuttingDown = true;
  if (flushTimer) {
    clearInterval(flushTimer);
    flushTimer = null;
  }
  await flushMetrics();
  server.close(() => {
    pool.end().catch(() => {}).finally(() => process.exit(0));
  });
  setTimeout(() => process.exit(0), 5000).unref();
};

process.on("SIGTERM", () => {
  void shutdown();
});
process.on("SIGINT", () => {
  void shutdown();
});
