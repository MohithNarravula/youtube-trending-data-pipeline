# Step 1: S3 storage

Terraform manages the pipeline's S3 buckets, IAM roles, Lambda functions, Glue resources, SNS topic and Step Functions state machine.

Run `terraform init`, `terraform validate`, and `terraform plan`. Review the full plan before applying. If it proposes deleting existing resources, stop and investigate the state. Do not apply an old saved plan after changing the configuration.

After applying, run from PowerShell in this directory:

```powershell
bash ../../scripts/aws_copy.sh
```

Terraform generates `scripts/information.md` from managed bucket resources on apply. The upload script reads the Bronze name from that file and uses AWS CLI credentials and Bash to upload historical files from `data/`. The inventory is generated: manual edits will be overwritten, and Terraform removes it during destroy. Add future service names to its Terraform definition. S3 storage incurs charges and versioning retains old versions.

The cleanup script previews deletion and asks for confirmation; it does not empty versioned buckets.

After the crawler finishes, run `../../scripts/update-glue-tables.ps1` from this directory. It queries Glue and generates `scripts/glue-tables.md`, separate from Terraform's `information.md`. It identifies the Bronze statistics table by its S3 location and fails if the match is missing or ambiguous. Terraform reads both job table names from that file. The Silver output name is configured, not discovered: refreshes preserve it, or set it with `-SilverStatisticsTable`. If the file does not exist, provide that argument on the first refresh. Refresh after crawler changes and create a new plan. Use `-Region` for a region other than `us-east-2`.

## Lambda reference layer

Set `lambda_layer_arns` to an AWS SDK for pandas public layer ARN matching the deployment region, Python 3.12, and x86_64. Terraform attaches the AWS-provided layer to the reference Lambda; no local dependency build is required. The ingestion Lambda uses runtime-provided boto3 and does not require this layer.

Terraform creates Lambda deployment ZIPs in `terraform/pipeline/.build/`. Ensure that directory exists before running Terraform; it is ignored by Git.
