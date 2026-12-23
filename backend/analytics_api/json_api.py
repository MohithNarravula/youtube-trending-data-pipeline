"""Read-only API for manifest-declared JSON summaries in the YouTube Gold layer."""
import gzip
import json
import os
import time

import boto3

S3 = boto3.client("s3")
BUCKET = os.environ["GOLD_BUCKET"]
MANIFEST_KEY = os.environ.get("DASHBOARD_MANIFEST_KEY", "youtube/dashboard_summaries/dashboard_manifest.json")
PREFIXES = {
    "trending": os.environ.get("TRENDING_PREFIX", "youtube/dashboard_summaries/trending/"),
    "channels": os.environ.get("CHANNEL_PREFIX", "youtube/dashboard_summaries/channels/"),
    "categories": os.environ.get("CATEGORY_PREFIX", "youtube/dashboard_summaries/categories/"),
}
ALLOWED_ORIGIN = os.environ.get("ALLOWED_ORIGIN", "*")


def reply(status, body):
    return {"statusCode": status, "headers": {
        "Content-Type": "application/json", "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
        "Access-Control-Allow-Methods": "GET,OPTIONS", "Access-Control-Allow-Headers": "Content-Type",
        "Cache-Control": "public, max-age=300",
    }, "body": json.dumps(body, default=str)}


def number(raw):
    try:
        return float(raw or 0)
    except (TypeError, ValueError):
        return 0


def value(row, *names, default=None):
    normalized = {str(key).lower().replace("-", "_"): item for key, item in row.items()}
    for name in names:
        found = normalized.get(name.lower().replace("-", "_"))
        if found is not None:
            return found
    return default


def decode_json(raw, key):
    if key.lower().endswith(".gz"):
        raw = gzip.decompress(raw)
    text = raw.decode("utf-8")
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        return [json.loads(line) for line in text.splitlines() if line.strip()]


def load_key(key):
    return decode_json(S3.get_object(Bucket=BUCKET, Key=key)["Body"].read(), key)


def latest_json_key(prefix):
    """Return the newest non-empty JSON result in a Glue summary folder."""
    found, token = [], None
    while True:
        request = {"Bucket": BUCKET, "Prefix": prefix}
        if token:
            request["ContinuationToken"] = token
        page = S3.list_objects_v2(**request)
        found.extend(item for item in page.get("Contents", []) if item.get("Size", 0) > 0 and not item["Key"].rsplit("/", 1)[-1].startswith(("_", ".")))
        if not page.get("IsTruncated"):
            break
        token = page["NextContinuationToken"]
    if not found:
        raise FileNotFoundError(f"No summary data files found at s3://{BUCKET}/{prefix}")
    json_files = [item for item in found if item["Key"].lower().endswith((".json", ".jsonl", ".ndjson", ".json.gz", ".jsonl.gz"))]
    return max(json_files or found, key=lambda item: item["LastModified"])["Key"]


def load_summary(source):
    """Load either an exact object key or the newest Glue JSON file under a prefix."""
    source = source.lstrip("/")
    if not source.startswith("youtube/dashboard_summaries/") or ".." in source.split("/"):
        raise ValueError("Summary location is outside the approved prefix")
    key = source if source.lower().endswith((".json", ".jsonl", ".ndjson", ".gz")) else latest_json_key(source.rstrip("/") + "/")
    return load_key(key), key


def rows(payload):
    if isinstance(payload, list):
        return [item for item in payload if isinstance(item, dict)]
    if not isinstance(payload, dict):
        return []
    for key in ("data", "items", "records", "results", "rows"):
        if isinstance(payload.get(key), list):
            return [item for item in payload[key] if isinstance(item, dict)]
    return [payload]


def make_ranked(payload):
    return sorted(({
        "name": str(value(row, "name", "channel_title", "channel_name", "channel", "category_name", "category", default="Uncategorized")),
        "views": number(value(row, "views", "total_views", "view_count")),
        "videos": number(value(row, "videos", "video_count", "trending_video_count", "total_videos")),
    } for row in rows(payload)), key=lambda item: item["views"], reverse=True)[:8]


def legacy_dashboard(days):
    """Keep the deployed three-file dashboard working until Glue writes the manifest."""
    trending_payload, trending_key = load_summary(PREFIXES["trending"])
    channels_payload, channels_key = load_summary(PREFIXES["channels"])
    categories_payload, categories_key = load_summary(PREFIXES["categories"])
    trend_rows = rows(trending_payload)
    aggregate = trend_rows[0] if len(trend_rows) == 1 else {}
    views = number(value(aggregate, "total_views", "views")) or sum(number(value(row, "views", "total_views")) for row in trend_rows)
    likes = number(value(aggregate, "total_likes", "likes")) or sum(number(value(row, "likes", "total_likes")) for row in trend_rows)
    videos = number(value(aggregate, "trending_videos", "video_count", "total_videos")) or len(trend_rows)
    trend = [{"date": str(value(row, "date", "trending_date", default=""))[:10], "views": number(value(row, "views", "total_views")), "videos": number(value(row, "videos", "video_count"))} for row in trend_rows if value(row, "date", "trending_date")]
    channels, categories = make_ranked(channels_payload), make_ranked(categories_payload)
    return {"period_days": days, "generated_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "metrics": {"trending_videos": videos, "total_views": views, "total_likes": likes, "avg_views": number(value(aggregate, "avg_views")) or (views / videos if videos else 0)},
        "trend": sorted(trend, key=lambda item: item["date"], reverse=True)[:14], "top_channels": channels, "top_categories": categories,
        "insights": [f"{channels[0]['name'] if channels else 'No channel summary'} leads the curated channel summary by views.", f"{categories[0]['name'] if categories else 'No category summary'} is the highest-view category in the Gold summary."],
        "sources": {"trending": trending_key, "channels": channels_key, "categories": categories_key}, "manifest_mode": "legacy"}


def manifest_dashboard(days):
    manifest = load_key(MANIFEST_KEY)
    summaries = manifest.get("summaries", []) if isinstance(manifest, dict) else []
    if not summaries:
        raise ValueError("dashboard_manifest.json has no summaries array")
    base = MANIFEST_KEY.rsplit("/", 1)[0] + "/"
    sections, sources = {}, {}
    for summary in summaries:
        if not isinstance(summary, dict) or not summary.get("id") or not summary.get("source"):
            continue
        source = str(summary["source"])
        source = source if source.startswith("youtube/") else base + source
        payload, key = load_summary(source)
        section = {name: item for name, item in summary.items() if name != "source"}
        section["data"] = rows(payload)
        sections[summary["id"]] = section
        sources[summary["id"]] = key
    return {"period_days": days, "generated_at": manifest.get("generated_at", time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())),
        "manifest_version": manifest.get("version", 1), "manifest_mode": "manifest", "sections": sections, "sources": sources}


def handler(event, _context):
    if event.get("requestContext", {}).get("http", {}).get("method") == "OPTIONS":
        return reply(204, {})
    try:
        raw_days = (event.get("queryStringParameters") or {}).get("days", "30")
        days = max(1, min(int(raw_days), 365))
        try:
            return reply(200, manifest_dashboard(days))
        except S3.exceptions.NoSuchKey:
            return reply(200, legacy_dashboard(days))
    except Exception as error:
        print(f"Dashboard data error: {error}")
        code = getattr(error, "response", {}).get("Error", {}).get("Code", "")
        if isinstance(error, FileNotFoundError) or code in ("NoSuchBucket", "NoSuchKey", "404"):
            return reply(200, {"state": "NOT_DEPLOYED_OR_EMPTY", "message": "No Gold analytics are available yet.", "sections": {}})
        return reply(503, {"message": "Analytics are temporarily unavailable.", "state": "UNKNOWN"})
