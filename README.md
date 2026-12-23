# YouTube Trending Analytics Platform

**A cloud-first data engineering portfolio project integrating historical YouTube datasets, live API ingestion, AWS medallion processing, and a standalone React analytics dashboard.**

The platform brings together historical YouTube trending-video CSVs, category reference JSON, and regional requests to the YouTube Data API. It stores raw data in **Amazon S3 Bronze**, transforms supported datasets to **Silver Parquet**, checks data quality, and publishes **Gold analytics and dashboard-ready JSON summaries**. A separate **React + Vite website** displays those summaries through a **read-only REST API**, without exposing the Gold S3 bucket to browsers.

> **Implementation status (documented project snapshot):** This repository includes working infrastructure and application components, with the integration and data-quality limitations documented below. Historical statistics processing is supported for a configured subset of regions; the live statistics JSON path is **not yet a fully integrated Bronze-to-Silver process**. The current dashboard is **analytics-only**—it does not provide pipeline control or infrastructure destruction.

## Contents

- [Architecture](#architecture)
- [Medallion architecture: Bronze, Silver, Gold](#medallion-architecture-bronze-silver-gold)
- [How the platform works](#how-the-platform-works)
- [AWS services and technologies](#aws-services-and-technologies)
- [Analytics outputs](#analytics-outputs)
- [Supported regions and data sources](#supported-regions-and-data-sources)
- [Example Athena query](#example-athena-query)
- [Repository structure](#repository-structure)
- [Prerequisites and configuration](#prerequisites-and-configuration)
- [1. Deploy the analytics website](#1-deploy-the-analytics-website)
- [2. Deploy the AWS data pipeline](#2-deploy-the-aws-data-pipeline)
- [3. Load historical data](#3-load-historical-data)
- [4. Execute and verify](#4-execute-and-verify)
- [Monitoring and troubleshooting](#monitoring-and-troubleshooting)
- [Known limitations](#known-limitations)
- [Resource cleanup](#resource-cleanup)
- [Engineering decisions](#engineering-decisions)
- [Reference and attribution](#reference-and-attribution)

## Architecture

![YouTube Trending Analytics Platform — AWS data pipeline and independent dashboard infrastructure](docs/YouTube_Trending_Analytics_Architecture.png)

**Two independent Terraform roots** manage the infrastructure:

| Terraform root | Responsibility | Lifecycle |
| --- | --- | --- |
| `terraform/pipeline/` | S3 Bronze, Silver and Gold; Lambda; Glue; Data Catalog; Athena-based checks; Step Functions; IAM; SNS and supporting resources | Deployed and destroyed independently |
| `terraform/dashboard/` | React static website on S3 + CloudFront; API Gateway; read-only analytics Lambda and supporting resources | Can be deployed *before* the pipeline, and remain online when the pipeline is removed |

The flow above describes the components, **not a guarantee that every path is integrated**. In particular, the **Bronze crawler is created separately and must currently be run manually**; it is not started by the deployed Step Functions workflow. The statistics Glue job's catalog input is configured for historical datasets, while the live API JSON format needs further integration.

### Data flow at a glance

```mermaid
flowchart LR
    H[Historical CSV and category JSON] --> B[(S3 Bronze)]
    Y[YouTube Data API] --> I[Ingestion Lambda]
    I --> B
    B --> C[Glue crawler - manual]
    C --> CAT[(Glue Data Catalog)]
    CAT --> G1[Glue statistics ETL]
    B --> R[Reference JSON Lambda]
    G1 --> S[(S3 Silver - Parquet)]
    R --> S
    S --> Q[Data quality Lambda / Athena]
    Q --> G2[Glue Gold ETL]
    G2 --> G[(S3 Gold - analytics + JSON summaries)]
    G --> L[Read-only analytics Lambda]
    L --> A[API Gateway]
    A --> W[React dashboard in browser]
    STATIC[(Website S3)] --> CF[CloudFront]
    CF --> W
    SF[Step Functions] -. orchestrates .-> I
    SF -. orchestrates .-> R
    SF -. orchestrates .-> G1
    SF -. orchestrates .-> Q
    SF -. orchestrates .-> G2
    SF -. notifications .-> N[SNS]
```

> The browser **never reads the Gold bucket directly**. The browser downloads the site through CloudFront, then requests analytics from API Gateway and its read-only backend Lambda.

## Medallion architecture: Bronze, Silver, Gold

The project follows the **Medallion Architecture**, a layered data engineering design that progressively transforms source data into analytics-ready datasets. The three layers are implemented with **separate Amazon S3 buckets**, and the Glue Data Catalog tracks relevant datasets and tables.

```mermaid
flowchart LR
    SOURCES["Historical YouTube CSV/JSON<br/>+ live YouTube API JSON"] --> BRONZE
    subgraph MEDALLION["AWS S3 Medallion Architecture"]
        direction LR
        BRONZE["BRONZE<br/>Raw source files<br/>CSV and JSON"] --> PROCESS["AWS Glue PySpark<br/>+ reference-data Lambda"]
        PROCESS --> SILVER["SILVER<br/>Cleaned, validated,<br/>deduplicated Parquet"]
        SILVER --> QUALITY["Data quality checks<br/>Lambda + Athena"]
        QUALITY --> GOLD_JOB["AWS Glue<br/>Analytical transformations"]
        GOLD_JOB --> GOLD["GOLD<br/>Curated analytics<br/>Parquet + JSON summaries"]
    end
    GOLD --> API["Read-only Analytics API<br/>API Gateway + Lambda"]
    API --> DASH["React Analytics Dashboard"]
    classDef bronze fill:#fff0df,stroke:#c77918,color:#4b341a;
    classDef silver fill:#e8edf3,stroke:#73849a,color:#1e293b;
    classDef gold fill:#fff3c2,stroke:#c59c29,color:#533e10;
    class BRONZE bronze;
    class SILVER silver;
    class GOLD gold;
```

| Medallion layer | Purpose | Data and processing |
| --- | --- | --- |
| **Bronze — Raw** | Preserve original source records for traceability and reprocessing | Historical trending statistics CSV, category-reference JSON, and raw regional YouTube API responses |
| **Silver — Cleansed** | Standardize schemas and prepare reliable, queryable data | Glue PySpark statistics transformations and Lambda reference-data conversion into partitioned Parquet, with validation and deduplication |
| **Gold — Analytics-ready** | Publish business-focused outputs | Glue-based regional, channel, and category aggregations; Parquet datasets and dashboard-ready JSON summaries |

**Current implementation boundary:** The statistics crawler and Bronze-to-Silver Glue job principally cover the historical CSV path. Raw live YouTube API JSON is written into Bronze, but **the live statistics JSON-to-Silver integration is not yet complete**. The diagram represents the intended end-to-end architecture; consult [Known limitations](#known-limitations) for the verified implementation status.

The **full AWS architecture diagram above** additionally shows orchestration, the independent Terraform projects, website hosting, and the API boundary.

## How the platform works

| Stage | Input | Processing | Output |
| --- | --- | --- | --- |
| **Ingest** | YouTube API regional data; historical CSV / category JSON | Lambda requests live regional data; historical uploader copies source files | Raw JSON and historical files in Bronze S3 |
| **Discover** | Supported historical Bronze prefixes | A manually run Glue crawler detects schemas and partitions | Bronze metadata in Glue Data Catalog |
| **Silver: statistics** | Cataloged historical statistics | Glue PySpark validates, casts, deduplicates, derives engagement measures | Cleansed statistics Parquet |
| **Silver: reference** | S3 reference JSON events or supported workflow payloads | Lambda normalizes and deduplicates video category data | Category reference Parquet |
| **Quality** | Silver Catalog tables | Lambda checks data using Athena | Results used as the quality gate |
| **Gold** | Validated Silver data | Glue builds curated regional, channel and category analytics | Parquet datasets plus dashboard-ready summaries |
| **Serve** | Gold summaries | Read-only Lambda exposes results through API Gateway | React analytics dashboard |

### Analytics website — the new addition

The repository now includes a **React + Vite analytics dashboard**, hosted as static assets in S3 and delivered via Amazon CloudFront. Its **read-only analytics API** is deployed using API Gateway and AWS Lambda, and it serves Gold-layer summaries without giving browser clients direct S3 access.

The website and API live in **`terraform/dashboard/`**, whose Terraform state is **independent** of `terraform/pipeline/`. This separation allows you to demonstrate a real website and its empty-data behavior *before* creating the data pipeline. It also keeps the site available when pipeline resources are intentionally destroyed.

The current site offers regional analytics and empty-data handling. **It does not include a Pipeline Health tab, Step Functions start button, or infrastructure destroy button.**

## AWS services and technologies

| Area | Technologies | Role |
| --- | --- | --- |
| Ingestion | YouTube Data API v3, Python, AWS Lambda | Collect regional video and reference data |
| Storage | Amazon S3, JSON, CSV, Parquet | Bronze / Silver / Gold data lake |
| Discovery | AWS Glue crawler, Glue Data Catalog | Register historical input and output datasets |
| Transformation | AWS Glue, PySpark, AWS SDK for pandas | Transform statistics and category data |
| Orchestration | AWS Step Functions | Execute ingestion, Silver jobs, quality checks and Gold ETL |
| Quality and query | Amazon Athena, data quality Lambda | Validate Silver data through queries |
| Monitoring | Amazon CloudWatch, Amazon SNS | Logs, execution visibility and alerting |
| Analytics backend | Amazon API Gateway, AWS Lambda | Serve public, read-only Gold summaries |
| Frontend | React, Vite, pnpm, S3 static hosting, CloudFront | Responsive analytics website |
| Infrastructure | Terraform, IAM | Separate pipeline and dashboard deployments |

## Analytics outputs

Gold provides three principal analytical dataset families:

| Dataset | Business questions |
| --- | --- |
| **Trending analytics** | Which regions and days have the highest trending volume, views and engagement? |
| **Channel analytics** | Which channels have the most trending videos, views and regional rank? |
| **Category analytics** | Which categories contribute the most views and engagement? |

The three intended Gold tables follow the source project's analysis-oriented structure. These are **expected business fields**; inspect the deployed Glue tables to confirm actual columns before executing SQL.

#### `trending_analytics` — regional daily metrics

| Field | Meaning |
| --- | --- |
| `region`, `trending_date_parsed` | Region and trending snapshot date |
| `total_videos`, `total_views`, `total_likes` | Daily volume and engagement counts |
| `avg_views_per_video`, `avg_like_ratio`, `avg_engagement_rate` | Average per-video performance measures |
| `unique_channels`, `unique_categories` | Distinct channel and category counts |

#### `channel_analytics` — channel rankings

| Field | Meaning |
| --- | --- |
| `channel_title`, `region` | Channel and regional context |
| `total_videos`, `total_views` | Trending videos and total observed views |
| `times_trending`, `rank_in_region` | Number of trending appearances and ranking |
| `avg_engagement_rate`, `categories` | Engagement and associated categories |

#### `category_analytics` — content categories

| Field | Meaning |
| --- | --- |
| `category`, `region`, `trending_date_parsed` | Category, country and date |
| `video_count`, `total_views` | Category activity |
| `avg_engagement_rate`, `view_share_pct` | Engagement and share of observed views |

The dashboard uses **Gold-derived JSON summaries** exposed through a read-only backend, rather than querying raw Bronze files from the frontend. Verify the actual Gold tables, analytical definitions, and summary object paths after deployment before treating the website as populated.

## Supported regions and data sources

The ingestion Lambda is configured to request these ten regions by default. **This is not the same as claiming that every region is currently processed successfully into Silver or Gold.** The historical statistics job is currently restricted to four regions.

| Code | Region | Currently selected for historical statistics ETL? |
| --- | --- | --- |
| `US` | United States | Yes (`us`) |
| `GB` | United Kingdom | Yes (`gb`) |
| `CA` | Canada | Yes (`ca`) |
| `IN` | India | Yes (`in`) |
| `DE` | Germany | No |
| `FR` | France | No |
| `JP` | Japan | No |
| `KR` | South Korea | No — historical CSV encoding issue investigated |
| `MX` | Mexico | No |
| `RU` | Russia | No |

- **Historical backfill:** Regional YouTube trending-video CSVs and category reference JSON files provided under `data/`.
- **Live collection:** YouTube Data API v3, with quota limits and availability determined by the API.
- **Output:** Gold Parquet analytical tables and dashboard-oriented JSON summaries, where successfully published.

## Example Athena query

After you have verified that `channel_analytics` exists in the Gold Glue database, you can query the ten leading channels for a selected region:

```sql
SELECT
    channel_title,
    region,
    total_videos,
    total_views,
    times_trending,
    avg_engagement_rate,
    rank_in_region
FROM yt_pipeline_gold_dev.channel_analytics
WHERE LOWER(region) = 'us'
  AND rank_in_region <= 10
ORDER BY rank_in_region;
```

This is an **example against the intended Gold schema**. Adjust the database and column names to your actual deployed Catalog. Country-code casing is normalized in the query to avoid assuming it is stored as uppercase.


## Repository structure

```text
.
├── backend/
│   └── analytics_api/        # Public, read-only Gold summary API
├── data/                     # Local historical datasets
├── data_quality/             # Athena-based data-quality Lambda
├── docs/
│   └── architecture.png      # Current diagram (copy the supplied asset here)
├── frontend/                 # React + Vite analytics dashboard
├── glue_jobs/                # Bronze → Silver, Silver → Gold PySpark jobs
├── iam_permission/           # IAM JSON templates
├── lambdas/                  # API ingestion and reference JSON transform
├── scripts/                  # Historical upload and Glue inventory helpers
├── step_functions/           # State machine template
└── terraform/
    ├── dashboard/            # Website and API; independent Terraform state
    └── pipeline/             # Data platform; independent Terraform state
```

**Generated artifacts** such as `.terraform/`, Terraform state, saved plan files, `terraform/pipeline/.build/`, packaged ZIPs, `frontend/dist/` and generated inventories should not be committed as source. Protect local state and plans: they may contain sensitive values.

## Prerequisites and configuration

- AWS account and AWS CLI credentials authorized for the exact Terraform actions being planned.
- Terraform, PowerShell and Bash (for the historical uploader).
- Node.js and `pnpm` for the React frontend build.
- YouTube Data API v3 key and sufficient API quota for the selected regions.
- A compatible AWS SDK for pandas Lambda layer ARN for the deployed **region**, **Python 3.12**, and **x86_64**. The reference and quality Lambdas depend on it.
- Historical source files under `data/` matching the paths expected by `scripts/aws_copy.sh`.

> **Region consistency:** The pipeline currently defaults to `us-east-1`, whereas the dashboard defaults to `us-east-2`. **Explicitly configure both roots for the same AWS region, project name and environment.** All command examples below use `us-east-2` and PowerShell. Confirm actual deployed names before executing commands.

## 1. Deploy the analytics website

The website can be deployed **before** the pipeline. Terraform uploads files from `frontend/dist/`, so build the frontend first.

From the repository root:

```powershell
cd frontend
pnpm install --frozen-lockfile
pnpm run build
cd ../terraform/dashboard

terraform init
terraform validate
terraform plan '-out=dashboard.tfplan'
```

Review the plan and then apply it:

```powershell
terraform apply dashboard.tfplan
terraform output website_url
```

Before pipeline deployment, the dashboard should render an **empty-data state** instead of failing when Gold datasets are absent.

**State isolation:** Dashboard and pipeline use independent Terraform state. For collaborative or long-lived use, configure **two separate secure remote state backends with locking**; do not share or copy one root's state into the other.

## 2. Deploy the AWS data pipeline

From `terraform/dashboard/`:

```powershell
cd ../pipeline
```

If `terraform.tfvars` already exists, **edit it rather than overwriting it**. Otherwise:

```powershell
Copy-Item terraform.tfvars.example terraform.tfvars
notepad terraform.tfvars
```

Set or review the AWS region, project name, environment, alert email (if desired), and compatible `lambda_layer_arns`.

Use a local environment variable for your YouTube API key rather than committing it in a tracked file:

```powershell
$env:TF_VAR_youtube_api_key = '<your-youtube-api-key>'
New-Item -ItemType Directory -Force .build

terraform init
terraform validate
terraform plan '-out=pipeline.tfplan'
```

> If `youtube_api_key` is also assigned in a `.tfvars` file, that file's value takes precedence over `TF_VAR_youtube_api_key`. Avoid retaining a duplicate there.

Review before applying:

```powershell
terraform apply pipeline.tfplan
terraform output
```

Terraform state and saved plans **can expose secrets**, even if the original key was supplied through an environment variable. Restrict access and never commit them. If SNS email alerts are configured, confirm the subscription email.

## 3. Load historical data

From `terraform/pipeline/`, upload the historical files:

```powershell
bash ../../scripts/aws_copy.sh
```

Terraform produces `scripts/information.md` containing resource names; the upload helper reads the Bronze bucket name from this file. If the S3 event notification is configured, uploading reference JSON can independently invoke the reference Lambda.

### Run the historical Bronze crawler

**The crawler is not currently started by Step Functions.** Start it explicitly and wait for completion:

```powershell
aws glue start-crawler `
  --name yt-data-pipeline-bronze-crawler-dev `
  --region us-east-2

aws glue get-crawler `
  --name yt-data-pipeline-bronze-crawler-dev `
  --region us-east-2 `
  --query 'Crawler.{State:State,LastCrawl:LastCrawl}'
```

The crawler name assumes default naming and the `dev` environment. Verify its table output and `region` partitions; crawler classification does **not** guarantee a particular table name or number of tables.

Refresh your local Glue table inventory:

```powershell
../../scripts/update-glue-tables.ps1
```

On a first run, the helper may require `-SilverStatisticsTable clean_statistics`; refer to [`terraform/pipeline/README.md`](terraform/pipeline/README.md). If inventory changes affect Terraform job arguments, create and apply a **new Terraform plan**.

## 4. Execute and verify

From `terraform/pipeline/`, trigger one state machine execution:

```powershell
$stateMachineArn = terraform output -raw state_machine_arn

aws stepfunctions start-execution `
  --state-machine-arn $stateMachineArn `
  --region us-east-2
```

Use the **AWS Step Functions console** to monitor its states, **CloudWatch** for Lambda/Glue logs, and the **S3/Glue Catalog** for processed outputs. Review data-quality results in addition to the execution's top-level status.

**Validation checklist**

- [ ] The website URL loads and shows a sensible empty state when Gold is absent.
- [ ] The Bronze bucket contains the historical inputs and/or ingested JSON.
- [ ] The crawler completed and produced the expected historical statistics table and partitions.
- [ ] The Bronze-to-Silver job completed for the configured regions.
- [ ] Silver Parquet datasets and their Catalog tables exist.
- [ ] Data quality checks and the Gold job produced the intended results.
- [ ] The analytics API returns expected read-only responses from real Gold summaries.
- [ ] The React dashboard displays real regional, channel and category insights.
- [ ] The website remains reachable when only the pipeline Terraform resources are removed.

## Monitoring and troubleshooting

| Symptom | Where to inspect | Notes |
| --- | --- | --- |
| Glue cannot find the Bronze table | Glue Catalog → tables/partitions; inventory helper | A crawler may infer a different table name |
| `Unable to parse file` on historical CSV | Source encoding, classifier, Glue job logs | Previous inputs have included invalid UTF-8 bytes |
| Reference Lambda reports no `processed` records | Lambda test event / S3 notification payload | A generic `hello-world` event contains no S3 record |
| Data quality fails | Athena queries, Lambda logs, Catalog schema | Current checks are limited to sampled rows and have timestamp caveats |
| Step Functions reports `SUCCEEDED` but output is missing | Per-state outputs and failure notifications | Some notification error paths terminate normally |
| Dashboard has no data | Gold JSON summaries, analytics Lambda logs, API responses | Website and pipeline deploy independently |

## Known limitations

This project reports the limitations of the current implementation rather than presenting planned features as delivered:

1. **Historical vs. live statistics:** Historical statistics are CSV while the API produces JSON in dated folders. The current crawler excludes the live statistics folders; the statistics job does **not** yet implement a complete standalone live-JSON ingestion path into Silver.
2. **Limited historical regions:** The Bronze-to-Silver statistics job currently filters to **`ca`, `gb`, `us`, and `in`**, while the ingestion Lambda requests additional regions.
3. **Sampling and freshness:** The quality Lambda checks up to **10,000 rows per table**. Missing or unreadable timestamps can cause the freshness check to be skipped while shown as passed.
4. **Crawler execution:** The historical crawler is a separate manual step, outside the current state machine.
5. **Failure semantics:** Certain SNS failure-notification states end normally. A quality Lambda invocation failure does not have a dedicated catch in the current workflow.
6. **File encoding:** Some historical CSV source files have contained invalid UTF-8 sequences. Input encoding should be validated before expanding regional processing.
7. **Dashboard verification:** The Gold JSON summary objects, API responses, and frontend must be tested together with real data after deployment.
8. **No operations controls in website:** The current React website is an **analytics dashboard**, not a pipeline operations console and not a Terraform resource-destruction interface.

## Resource cleanup

The two Terraform projects are **destroyed independently**, and the website can remain operational after pipeline removal. Always verify account, region, bucket names and state before deletion.

> **Destructive operation:** `empty-pipeline-buckets.ps1` **permanently deletes S3 object versions** from the buckets it targets. This is optional only if you wish to destroy all the data, and it must never be executed casually. Terraform may be unable to delete nonempty versioned buckets unless they are emptied. Resource usage and retained logs may still incur charges.

**Pipeline cleanup — from `terraform/pipeline/`:**

```powershell
# Only if you explicitly intend permanent deletion of all bucket data:
.\empty-pipeline-buckets.ps1 -AccountId '<your-12-digit-aws-account-id>' -Region 'us-east-2'

terraform plan -destroy '-out=pipeline-destroy.tfplan'
terraform show pipeline-destroy.tfplan
terraform apply pipeline-destroy.tfplan
```

**Website cleanup — from `terraform/dashboard/`:**

```powershell
terraform plan -destroy '-out=dashboard-destroy.tfplan'
terraform show dashboard-destroy.tfplan
terraform apply dashboard-destroy.tfplan
```

Destroy plans should be generated anew after configuration or state changes. See the individual Terraform READMEs for implementation-specific details.

## Engineering decisions

**Why two Terraform roots?** The dashboard can be shown and tested before the pipeline exists, and it does not disappear during pipeline teardown. It also makes cleanup boundaries explicit. Separate states are not, by themselves, an authorization boundary: permissions and dependencies must be configured carefully.

**Why a read-only analytics API?** It keeps Gold S3 private and separates frontend presentation from backend data access. This API is public, so expose only content authorized for public access and use appropriate request limits and monitoring.

**Why Bronze–Silver–Gold?** Raw landing, validated datasets and curated business outputs have distinct contracts, processing steps and failure boundaries.

**Why disclose limitations?** Data engineering quality is demonstrated through reproducible results, measured behavior and honest documentation—not by claiming every data path is production-ready.

## Portfolio demonstration checklist

For a reproducible demonstration, capture evidence of: a clean `terraform plan` for both infrastructure roots, a functioning CloudFront website, Bronze inputs and crawler results, one successful Silver ETL run, Gold tables and JSON summaries, verified API responses, and the React UI displaying the real data. Also capture any failed run and its CloudWatch/Step Functions diagnosis; avoid presenting empty dashboards or intended output schemas as demonstrated results.

## Reference and attribution

This project builds upon the architectural learning pattern demonstrated by [Darshil Parmar's YouTube Trending Data Pipeline](https://github.com/darshilparmar/youtube-data-piepline-aws-s3-lambda-glue-athena-stepfunction/blob/main/README.md), while documenting this repository's own Terraform roots, deployment procedures, backend API, React dashboard and current constraints. The reference repository is **not** treated as proof of functionality in this implementation.

---

**Project focus:** AWS Data Engineering · Python · SQL · PySpark · ETL · S3 · Glue · Step Functions · Athena · Terraform · React · API Gateway
