"""
Glue Job: Silver → Gold (Analytics Aggregations + Dashboard JSON Summaries)
────────────────────────────────────────────────────────────────────────────
Reads cleansed YouTube statistics and reference data from the Silver layer,
joins category metadata, and produces analytics-ready outputs in the Gold layer.

Gold Parquet outputs:
  1. trending_analytics   — Daily trending metrics by region
  2. channel_analytics    — Channel performance metrics by region
  3. category_analytics   — Category performance metrics by region and date

Dashboard JSON outputs:
  1. dashboard_summaries/trending/
       - One compact KPI snapshot:
         trending videos, total views, total likes, average views,
         average engagement, and covered regions.

  2. dashboard_summaries/channels/
       - Top channels across all regions, ranked by total views.

  3. dashboard_summaries/categories/
       - Top categories across all regions, ranked by total views.

The Parquet outputs remain the main Gold data lake layer for Athena and
future analytics. The JSON outputs are small, precomputed snapshots intended
only for the React dashboard API. This avoids running Athena queries whenever
a dashboard user opens or refreshes the website.

Job Parameters:
    --JOB_NAME          — Glue job name
    --silver_database   — Silver Glue Data Catalog database
    --gold_bucket       — Gold S3 bucket name
    --gold_database     — Gold Glue Data Catalog database

Output paths:
    s3://<gold_bucket>/youtube/trending_analytics/
    s3://<gold_bucket>/youtube/channel_analytics/
    s3://<gold_bucket>/youtube/category_analytics/

    s3://<gold_bucket>/youtube/dashboard_summaries/trending/
    s3://<gold_bucket>/youtube/dashboard_summaries/channels/
    s3://<gold_bucket>/youtube/dashboard_summaries/categories/
"""

import sys
import json
import boto3
from awsglue.utils import getResolvedOptions
from pyspark.context import SparkContext
from awsglue.context import GlueContext
from awsglue.job import Job
from awsglue.dynamicframe import DynamicFrame

from pyspark.sql import functions as F
from pyspark.sql.window import Window

"""
Glue Job: Silver → Gold (Analytics Aggregations)
─────────────────────────────────────────────────
Reads cleansed statistics and reference data from Silver,
joins them, and produces business-level aggregations in the Gold layer.

Gold layer tables are optimized for analytics queries in Athena/QuickSight.

Gold tables produced:
  1. trending_analytics   — Daily trending summaries per region
  2. channel_analytics    — Channel performance metrics
  3. category_analytics   — Category-level trends over time

Job Parameters:
    --JOB_NAME              — Glue job name
    --silver_database       — Silver Glue catalog database
    --gold_bucket           — Gold S3 bucket
    --gold_database         — Gold Glue catalog database
"""

# ── Job Setup ────────────────────────────────────────────────────────────────
args = getResolvedOptions(sys.argv, [
    "JOB_NAME",
    "silver_database",
    "gold_bucket",
    "gold_database",
])

sc = SparkContext()
glueContext = GlueContext(sc)
spark = glueContext.spark_session
job = Job(glueContext)
job.init(args["JOB_NAME"], args)
logger = glueContext.get_logger()

SILVER_DB = args["silver_database"]
GOLD_BUCKET = args["gold_bucket"]
GOLD_DB = args["gold_database"]


# ── Read Silver Tables ──────────────────────────────────────────────────────
logger.info("Reading Silver layer tables...")

stats_dyf = glueContext.create_dynamic_frame.from_catalog(
    database=SILVER_DB,
    table_name="clean_statistics",
    transformation_ctx="stats",
)
stats_df = stats_dyf.toDF()
logger.info(f"Statistics records: {stats_df.count()}")

# ── Read Reference Data (optional) + Build category lookup ───────────────────
logger.info("Attempting to read Silver reference data for category names...")

try:
    ref_dyf = glueContext.create_dynamic_frame.from_catalog(
        database=SILVER_DB,
        table_name="clean_reference_data",
        transformation_ctx="ref",
    )
    ref_df = ref_dyf.toDF()

    category_lookup = None

    # Some crawlers flatten nested fields in different ways; handle common cases
    if "id" in ref_df.columns and "snippet.title" in ref_df.columns:
        category_lookup = ref_df.select(
            F.col("id").cast("long").alias("category_id"),
            F.col("`snippet.title`").alias("category_name"),
        ).dropDuplicates(["category_id"])

    elif "id" in ref_df.columns and "snippet_title" in ref_df.columns:
        category_lookup = ref_df.select(
            F.col("id").cast("long").alias("category_id"),
            F.col("snippet_title").alias("category_name"),
        ).dropDuplicates(["category_id"])

    else:
        logger.warn(
            "Could not find expected category title columns in reference data. "
            f"Columns found: {ref_df.columns}"
        )

    if category_lookup is not None:
        logger.info(f"Category lookup entries: {category_lookup.count()}")

        # Ensure join key types match
        if "category_id" in stats_df.columns:
            stats_df = stats_df.withColumn("category_id", F.col("category_id").cast("long"))

        stats_df = stats_df.join(
            F.broadcast(category_lookup),
            on="category_id",
            how="left",
        )

except Exception as e:
    logger.warn(f"Could not load reference data: {e}. Proceeding without category names.")

# ✅ Always guarantee category_name exists
if "category_name" not in stats_df.columns:
    stats_df = stats_df.withColumn("category_name", F.lit("Unknown"))
else:
    stats_df = stats_df.fillna("Unknown", subset=["category_name"])

# ══════════════════════════════════════════════════════════════════════════════
# GOLD TABLE 1: Trending Analytics (daily summaries per region)
# ══════════════════════════════════════════════════════════════════════════════
logger.info("Building Gold: trending_analytics...")

trending = stats_df.groupBy("region", "trending_date_parsed").agg(
    F.count("video_id").alias("total_videos"),
    F.sum("views").alias("total_views"),
    F.sum("likes").alias("total_likes"),
    F.sum("dislikes").alias("total_dislikes"),
    F.sum("comment_count").alias("total_comments"),
    F.avg("views").alias("avg_views_per_video"),
    F.avg("like_ratio").alias("avg_like_ratio"),
    F.avg("engagement_rate").alias("avg_engagement_rate"),
    F.max("views").alias("max_views"),
    F.countDistinct("channel_title").alias("unique_channels"),
    F.countDistinct("category_id").alias("unique_categories"),
)

trending = trending.withColumn("_aggregated_at", F.current_timestamp())

trending_path = f"s3://{GOLD_BUCKET}/youtube/trending_analytics/"
trending_dyf = DynamicFrame.fromDF(trending, glueContext, "trending")

sink1 = glueContext.getSink(
    connection_type="s3",
    path=trending_path,
    enableUpdateCatalog=True,
    updateBehavior="UPDATE_IN_DATABASE",
    partitionKeys=["region"],
)
sink1.setCatalogInfo(catalogDatabase=GOLD_DB, catalogTableName="trending_analytics")
sink1.setFormat("glueparquet", compression="snappy")
sink1.writeFrame(trending_dyf)
logger.info(f"  Written {trending.count()} rows → {trending_path}")

# ══════════════════════════════════════════════════════════════════════════════
# GOLD TABLE 2: Channel Analytics
# ══════════════════════════════════════════════════════════════════════════════
logger.info("Building Gold: channel_analytics...")

channel = stats_df.groupBy("channel_title", "region").agg(
    F.countDistinct("video_id").alias("total_videos"),
    F.sum("views").alias("total_views"),
    F.sum("likes").alias("total_likes"),
    F.sum("comment_count").alias("total_comments"),
    F.avg("views").alias("avg_views_per_video"),
    F.avg("engagement_rate").alias("avg_engagement_rate"),
    F.max("views").alias("peak_views"),
    F.count("trending_date_parsed").alias("times_trending"),
    F.min("trending_date_parsed").alias("first_trending"),
    F.max("trending_date_parsed").alias("last_trending"),
    F.collect_set("category_name").alias("categories"),
)

# Rank channels by total views within each region
window_rank = Window.partitionBy("region").orderBy(F.col("total_views").desc())
channel = channel.withColumn("rank_in_region", F.row_number().over(window_rank))
channel = channel.withColumn("_aggregated_at", F.current_timestamp())

channel_path = f"s3://{GOLD_BUCKET}/youtube/channel_analytics/"
channel_dyf = DynamicFrame.fromDF(channel, glueContext, "channel")

sink2 = glueContext.getSink(
    connection_type="s3",
    path=channel_path,
    enableUpdateCatalog=True,
    updateBehavior="UPDATE_IN_DATABASE",
    partitionKeys=["region"],
)
sink2.setCatalogInfo(catalogDatabase=GOLD_DB, catalogTableName="channel_analytics")
sink2.setFormat("glueparquet", compression="snappy")
sink2.writeFrame(channel_dyf)
logger.info(f"  Written {channel.count()} rows → {channel_path}")

# ══════════════════════════════════════════════════════════════════════════════
# GOLD TABLE 3: Category Analytics (trend over time)
# ══════════════════════════════════════════════════════════════════════════════
logger.info("Building Gold: category_analytics...")

category = stats_df.groupBy("category_name", "category_id", "region", "trending_date_parsed").agg(
    F.count("video_id").alias("video_count"),
    F.sum("views").alias("total_views"),
    F.sum("likes").alias("total_likes"),
    F.sum("comment_count").alias("total_comments"),
    F.avg("engagement_rate").alias("avg_engagement_rate"),
    F.countDistinct("channel_title").alias("unique_channels"),
)

# Category share of views per region per day
window_total = Window.partitionBy("region", "trending_date_parsed")
category = category.withColumn(
    "view_share_pct",
    F.round(F.col("total_views") / F.sum("total_views").over(window_total) * 100, 2)
)
category = category.withColumn("_aggregated_at", F.current_timestamp())

category_path = f"s3://{GOLD_BUCKET}/youtube/category_analytics/"
category_dyf = DynamicFrame.fromDF(category, glueContext, "category")

sink3 = glueContext.getSink(
    connection_type="s3",
    path=category_path,
    enableUpdateCatalog=True,
    updateBehavior="UPDATE_IN_DATABASE",
    partitionKeys=["region"],
)
sink3.setCatalogInfo(catalogDatabase=GOLD_DB, catalogTableName="category_analytics")
sink3.setFormat("glueparquet", compression="snappy")
sink3.writeFrame(category_dyf)
logger.info(f"  Written {category.count()} rows → {category_path}")



# ══════════════════════════════════════════════════════════════════════════════
# DASHBOARD JSON SUMMARIES + MANIFEST
# ══════════════════════════════════════════════════════════════════════════════
# These small JSON files are only for the React dashboard.
# The main Gold Parquet tables above remain the governed analytics layer
# for Athena, future analysis, and deeper investigation.

logger.info("Building manifest-driven dashboard JSON summaries...")

dashboard_base_path = f"s3://{GOLD_BUCKET}/youtube/dashboard_summaries"
dashboard_key_base = "youtube/dashboard_summaries"

# Write a compact DataFrame as JSON. mode('overwrite') refreshes that dashboard
# section whenever this Glue job runs.
def write_dashboard_json(dataframe, folder_name):
    output_path = f"{dashboard_base_path}/{folder_name}/"

    (
        dataframe
        .coalesce(1)
        .write
        .mode("overwrite")
        .json(output_path)
    )

    logger.info(f"Dashboard summary written: {output_path}")


# ─────────────────────────────────────────────────────────────────────────────
# 1. EXECUTIVE OVERVIEW
# ─────────────────────────────────────────────────────────────────────────────
# One KPI record for the top of the dashboard.
executive_overview = (
    stats_df
    .agg(
        F.count("video_id").cast("long").alias("trending_videos"),
        F.sum("views").cast("long").alias("total_views"),
        F.sum("likes").cast("long").alias("total_likes"),
        F.sum("comment_count").cast("long").alias("total_comments"),
        F.avg("views").alias("avg_views"),
        F.avg("engagement_rate").alias("avg_engagement_rate"),
        F.countDistinct("region").alias("regions_covered"),
        F.countDistinct("channel_title").alias("unique_channels"),
        F.countDistinct("category_id").alias("unique_categories"),
    )
    .withColumn(
        "generated_at",
        F.date_format(F.current_timestamp(), "yyyy-MM-dd'T'HH:mm:ss'Z'"),
    )
)

write_dashboard_json(executive_overview, "executive_overview")


# ─────────────────────────────────────────────────────────────────────────────
# 2. DAILY TRENDS
# ─────────────────────────────────────────────────────────────────────────────
# Used for the dashboard line chart: total trending views by date.
daily_trends = (
    stats_df
    .groupBy("trending_date_parsed")
    .agg(
        F.count("video_id").alias("trending_videos"),
        F.sum("views").cast("long").alias("total_views"),
        F.sum("likes").cast("long").alias("total_likes"),
        F.sum("comment_count").cast("long").alias("total_comments"),
        F.avg("engagement_rate").alias("avg_engagement_rate"),
    )
    .withColumnRenamed("trending_date_parsed", "trending_date")
    .orderBy("trending_date")
)

write_dashboard_json(daily_trends, "daily_trends")


# ─────────────────────────────────────────────────────────────────────────────
# 3. REGIONAL INTELLIGENCE
# ─────────────────────────────────────────────────────────────────────────────
# Compares Canada, Great Britain, India, and the United States.
regional_intelligence = (
    stats_df
    .groupBy("region")
    .agg(
        F.count("video_id").alias("trending_videos"),
        F.sum("views").cast("long").alias("total_views"),
        F.sum("likes").cast("long").alias("total_likes"),
        F.sum("comment_count").cast("long").alias("total_comments"),
        F.avg("views").alias("avg_views"),
        F.avg("engagement_rate").alias("avg_engagement_rate"),
        F.countDistinct("channel_title").alias("unique_channels"),
        F.countDistinct("category_id").alias("unique_categories"),
    )
    .orderBy(F.desc("total_views"))
)

write_dashboard_json(regional_intelligence, "regional_intelligence")


# ─────────────────────────────────────────────────────────────────────────────
# 4. CONTENT STRATEGY
# ─────────────────────────────────────────────────────────────────────────────
# Category performance by region.
# opportunity_score favors high engagement with lower trending-video volume.
content_strategy = (
    stats_df
    .groupBy("region", "category_name", "category_id")
    .agg(
        F.count("video_id").alias("trending_videos"),
        F.sum("views").cast("long").alias("total_views"),
        F.sum("likes").cast("long").alias("total_likes"),
        F.sum("comment_count").cast("long").alias("total_comments"),
        F.avg("engagement_rate").alias("avg_engagement_rate"),
        F.countDistinct("channel_title").alias("unique_channels"),
    )
    .withColumn(
        "comment_rate_per_1k_views",
        F.when(
            F.col("total_views") > 0,
            F.round(F.col("total_comments") / F.col("total_views") * 1000, 3),
        ).otherwise(F.lit(0)),
    )
    .withColumn(
        "opportunity_score",
        F.when(
            F.col("trending_videos") > 0,
            F.round(
                F.col("avg_engagement_rate")
                * F.log(F.col("total_views") + F.lit(1))
                / F.log(F.col("trending_videos") + F.lit(2)),
                4,
            ),
        ).otherwise(F.lit(0)),
    )
    .orderBy(F.desc("total_views"))
)

write_dashboard_json(content_strategy, "content_strategy")


# ─────────────────────────────────────────────────────────────────────────────
# 5. CHANNEL INTELLIGENCE
# ─────────────────────────────────────────────────────────────────────────────
# A channel can be compared by views, engagement, repeat appearances,
# and number of regions where it trended.
channel_intelligence = (
    stats_df
    .groupBy("channel_title")
    .agg(
        F.countDistinct("video_id").alias("unique_videos"),
        F.count("trending_date_parsed").alias("times_trending"),
        F.sum("views").cast("long").alias("total_views"),
        F.sum("likes").cast("long").alias("total_likes"),
        F.sum("comment_count").cast("long").alias("total_comments"),
        F.avg("engagement_rate").alias("avg_engagement_rate"),
        F.countDistinct("region").alias("regions_covered"),
        F.collect_set("region").alias("regions"),
        F.max("views").cast("long").alias("peak_views"),
    )
    .orderBy(F.desc("total_views"))
    .limit(100)
)

write_dashboard_json(channel_intelligence, "channel_intelligence")


# ─────────────────────────────────────────────────────────────────────────────
# 6. VIDEO POPULARITY DRIVERS
# ─────────────────────────────────────────────────────────────────────────────
# Detail rows for scatter charts:
# views vs likes, views vs comments, and views vs engagement.
# Limited to 250 rows so the dashboard stays fast.
popularity_drivers = (
    stats_df
    .select(
        "video_id",
        "title",
        "channel_title",
        "category_name",
        "region",
        "trending_date_parsed",
        F.col("views").cast("long").alias("views"),
        F.col("likes").cast("long").alias("likes"),
        F.col("comment_count").cast("long").alias("comments"),
        "engagement_rate",
        "like_ratio",
    )
    .withColumn(
        "high_potential_score",
        F.when(
            F.col("views") > 0,
            F.round(
                F.col("engagement_rate")
                * F.log(F.col("views") + F.lit(1)),
                4,
            ),
        ).otherwise(F.lit(0)),
    )
    .orderBy(F.desc("high_potential_score"))
    .limit(250)
)

write_dashboard_json(popularity_drivers, "popularity_drivers")


# ─────────────────────────────────────────────────────────────────────────────
# 7. CUSTOMER RECOMMENDATIONS
# ─────────────────────────────────────────────────────────────────────────────
# These are observed-data recommendations, not guarantees or causal claims.
recommendation_rows = []

# Opportunity category: high engagement relative to competition.
best_opportunity = (
    content_strategy
    .filter(F.col("category_name") != "Unknown")
    .orderBy(F.desc("opportunity_score"))
    .limit(1)
    .collect()
)

if best_opportunity:
    item = best_opportunity[0]
    recommendation_rows.append({
        "title": f"Prioritize {item['category_name']} in {str(item['region']).upper()}",
        "message": (
            f"{item['category_name']} has a strong engagement-to-competition "
            f"signal in {str(item['region']).upper()}."
        ),
        "evidence": (
            f"Engagement: {round(float(item['avg_engagement_rate'] or 0), 2)}% "
            f"· Trending videos: {item['trending_videos']}"
        ),
    })

# Largest-view category in Canada.
top_canada_category = (
    content_strategy
    .filter(F.upper(F.col("region")) == "CA")
    .filter(F.col("category_name") != "Unknown")
    .orderBy(F.desc("total_views"))
    .limit(1)
    .collect()
)

if top_canada_category:
    item = top_canada_category[0]
    recommendation_rows.append({
        "title": f"{item['category_name']} leads view volume in Canada",
        "message": (
            f"{item['category_name']} has the largest observed total view volume "
            f"among Canadian trending categories."
        ),
        "evidence": f"Observed views: {item['total_views']}",
    })

# Strongest comment engagement category.
top_comment_category = (
    content_strategy
    .filter(F.col("category_name") != "Unknown")
    .orderBy(F.desc("comment_rate_per_1k_views"))
    .limit(1)
    .collect()
)

if top_comment_category:
    item = top_comment_category[0]
    recommendation_rows.append({
        "title": f"{item['category_name']} encourages unusually strong discussion",
        "message": (
            f"This category has the highest comments-per-1,000-views signal "
            f"in the current analytics snapshot."
        ),
        "evidence": (
            f"Comments per 1,000 views: "
            f"{round(float(item['comment_rate_per_1k_views'] or 0), 2)}"
        ),
    })

# Channel that trends in the most markets.
multi_region_channel = (
    channel_intelligence
    .filter(F.col("regions_covered") >= 2)
    .orderBy(F.desc("regions_covered"), F.desc("times_trending"))
    .limit(1)
    .collect()
)

if multi_region_channel:
    item = multi_region_channel[0]
    recommendation_rows.append({
        "title": f"{item['channel_title']} consistently trends across markets",
        "message": (
            f"This channel appears in multiple regional trending datasets, "
            f"making it a useful benchmark for cross-market content strategy."
        ),
        "evidence": (
            f"Regions covered: {item['regions_covered']} "
            f"· Trending appearances: {item['times_trending']}"
        ),
    })

# Create a stable empty row if the Silver layer happens to contain no data.
if not recommendation_rows:
    recommendation_rows.append({
        "title": "No recommendations available yet",
        "message": "Run the pipeline after Silver data is available.",
        "evidence": "No rows were found in the current snapshot.",
    })

recommendations = spark.createDataFrame(recommendation_rows)
write_dashboard_json(recommendations, "recommendations")


# ─────────────────────────────────────────────────────────────────────────────
# BACKWARD-COMPATIBLE SUMMARY FILES
# ─────────────────────────────────────────────────────────────────────────────
# Keep the current three folders so the existing API/dashboard still works
# until Terraform deploys the new manifest-aware Lambda code.
write_dashboard_json(executive_overview, "trending")

legacy_channels = (
    channel_intelligence
    .select(
        F.col("channel_title").alias("name"),
        "total_views",
        F.col("unique_videos").alias("trending_video_count"),
        "avg_engagement_rate",
        "regions_covered",
    )
)
write_dashboard_json(legacy_channels, "channels")

legacy_categories = (
    content_strategy
    .groupBy("category_name")
    .agg(
        F.sum("total_views").cast("long").alias("total_views"),
        F.sum("trending_videos").cast("long").alias("trending_video_count"),
        F.avg("avg_engagement_rate").alias("avg_engagement_rate"),
        F.countDistinct("region").alias("regions_covered"),
    )
    .withColumnRenamed("category_name", "name")
    .orderBy(F.desc("total_views"))
)
write_dashboard_json(legacy_categories, "categories")


# ─────────────────────────────────────────────────────────────────────────────
# DASHBOARD MANIFEST
# ─────────────────────────────────────────────────────────────────────────────
# Lambda reads this exact JSON file first, then loads every declared summary.
dashboard_manifest = {
    "version": 1,
    "generated_at": __import__("datetime").datetime.utcnow().strftime(
        "%Y-%m-%dT%H:%M:%SZ"
    ),
    "summaries": [
        {
            "id": "executive_overview",
            "title": "Executive overview",
            "type": "metrics",
            "source": "executive_overview/",
        },
        {
            "id": "daily_trends",
            "title": "Trending views over time",
            "type": "line",
            "source": "daily_trends/",
        },
        {
            "id": "regional_intelligence",
            "title": "Regional intelligence",
            "type": "bar",
            "source": "regional_intelligence/",
        },
        {
            "id": "content_strategy",
            "title": "Content strategy",
            "type": "category-analysis",
            "source": "content_strategy/",
        },
        {
            "id": "channel_intelligence",
            "title": "Channel intelligence",
            "type": "ranked-table",
            "source": "channel_intelligence/",
        },
        {
            "id": "popularity_drivers",
            "title": "Video popularity drivers",
            "type": "scatter",
            "source": "popularity_drivers/",
        },
        {
            "id": "recommendations",
            "title": "Customer recommendations",
            "type": "insights",
            "source": "recommendations/",
        },
    ],
}

s3_client = boto3.client("s3")

s3_client.put_object(
    Bucket=GOLD_BUCKET,
    Key=f"{dashboard_key_base}/dashboard_manifest.json",
    Body=json.dumps(dashboard_manifest, indent=2).encode("utf-8"),
    ContentType="application/json",
)

logger.info(
    f"Dashboard manifest written: "
    f"s3://{GOLD_BUCKET}/{dashboard_key_base}/dashboard_manifest.json"
)


logger.info("Gold layer build complete.")
job.commit()