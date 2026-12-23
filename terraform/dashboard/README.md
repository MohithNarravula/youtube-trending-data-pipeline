# Analytics dashboard infrastructure

This Terraform root deploys the public analytics website, its read-only API, and the API role that reads dashboard summaries from the pipeline Gold bucket. The pipeline is managed independently by `terraform/pipeline/` with its own state. Deploying or destroying the dashboard does not manage the pipeline resources.

Build the frontend with `pnpm install --frozen-lockfile` and `pnpm run build` in `frontend/`, then run `terraform init`, `terraform validate`, and `terraform plan` from this directory. Review the plan before applying. The analytics page can be deployed before the pipeline exists and should show an empty state until Gold summaries are available.

The API is publicly readable. Verify the data is appropriate for public access, and validate the deployed dashboard against real Gold summaries. This root defaults to local state; use an independently protected remote backend for shared deployments.
