#!/usr/bin/env bash
set -euo pipefail
project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bucket="$(sed -n 's/^[[:space:]]*"bronze"[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$project_dir/scripts/information.md" | head -n 1 | tr -d '\r')"
if [[ -z "$bucket" ]]; then
  echo "Bronze bucket not found in scripts/information.md." >&2
  exit 1
fi
data_dir="$project_dir/data"
if command -v aws >/dev/null 2>&1; then
  aws_cli="$(command -v aws)"
  windows_cli=false
elif command -v aws.exe >/dev/null 2>&1; then
  aws_cli="$(command -v aws.exe)"
  windows_cli=true
elif [[ -x "/mnt/c/Program Files/Amazon/AWSCLIV2/aws.exe" ]]; then
  aws_cli="/mnt/c/Program Files/Amazon/AWSCLIV2/aws.exe"
  windows_cli=true
else
  echo "AWS CLI was not found in Bash. Install it in this environment or add it to PATH." >&2
  exit 1
fi
if [[ "$windows_cli" == true ]] && command -v wslpath >/dev/null 2>&1; then
  data_dir="$(wslpath -w "$data_dir")"
fi
for region in CA DE FR GB IN JP KR MX RU US; do
  lower_region="$(printf '%s' "$region" | tr '[:upper:]' '[:lower:]')"
  "$aws_cli" s3 cp "$data_dir/${region}videos.csv" "s3://${bucket}/youtube/raw_statistics/region=${lower_region}/"
  "$aws_cli" s3 cp "$data_dir/${region}_category_id.json" "s3://${bucket}/youtube/raw_statistics_reference_data/region=${lower_region}/"
done
