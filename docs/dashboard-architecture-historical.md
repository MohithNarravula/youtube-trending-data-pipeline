# Historical design proposal (not current)

This file is retained for project history. It describes a proposed operations dashboard and control APIs that are not present in the current analytics-only implementation. See the root README for the current architecture.

---

# YouTube platform: dashboard implementation design

## Existing pipeline

`terraform/pipeline/` is the pipeline root (Project B). Its previous local state and backup were moved with the configuration; the state was empty following teardown. Do not infer current AWS deployment status from this document. The Gold job writes `youtube/dashboard_summaries/dashboard_manifest.json` plus summary folders in the Gold bucket. The state machine runs ingestion, a crawler, parallel Silver transformations, data quality, Gold and SNS.

Some failure notification states end normally, so an execution status of `SUCCEEDED` alone does not prove the data pipeline succeeded. Data-quality checks sample up to 10,000 rows. Processed/rejected counts are not consistently available. Surface these limits rather than inventing results.

## Independent dashboard (Project A)

Create a separate `terraform/dashboard/` root and state. Host a static frontend in private S3 behind CloudFront using origin access control. API Gateway exposes Lambda endpoints. Cognito authenticates administrators; the API validates JWTs and enforces an administrator group for start and cleanup operations. Public website content is separate from privileged APIs; never embed AWS credentials in the browser. The dashboard must still work when pipeline resources do not exist.

Use account, region and explicitly configured pipeline identity as discovery inputs, not hard dependencies on Project B outputs or state. Read-only API calls check named resources and query Step Functions execution history. Missing resources return `NOT_DEPLOYED`; insufficient access returns `UNKNOWN` with a diagnostic, not `NOT_DEPLOYED`. Pipeline deployment progress requires an explicit lifecycle record produced by the deployment workflow; describe/list calls alone cannot establish that Terraform is currently applying. Use a dashboard-owned DynamoDB control table for lifecycle, requests and idempotency records. If someone applies pipeline Terraform locally without reporting status, show observed availability and mark deployment progress unknown.

The analytics Lambda reads the Gold manifest and only approved summary prefixes using its own scoped S3 permissions. It returns a clear empty response when the bucket or manifest is missing. Manifest timestamps describe the data snapshot and must not be conflated with the latest successful workflow execution. Spark output consists of JSON part files within summary folders; handle pagination and parse newline-delimited JSON. Validate manifest paths against the approved prefix and bound response size.

## API contract

All responses include `observed_at`; operational responses distinguish `NOT_DEPLOYED`, `PROVISIONING`, `READY`, `RUNNING`, `FAILED`, `DESTROYING`, `DESTROYED`, and `UNKNOWN` where evidence supports them.

- `GET /analytics?region=...`: snapshot timestamp, manifest-backed metrics and datasets, or a typed empty/unavailable result.
- `GET /pipeline/resources`: observed resources, availability and lifecycle state with evidence and errors.
- `GET /pipeline/executions`: recent executions and latest confirmed successful pipeline run.
- `GET /pipeline/executions/{id}`: execution status, times, workflow events, quality results and available counts; absent values are `null` with a reason.
- `POST /pipeline/executions`: administrator only, requires an idempotency key. Atomically reserve the key and start a single Standard execution with a deterministic execution name; repeated requests return the same operation. Report ambiguous AWS failures without blindly starting another execution. Optionally reject a concurrent execution using a conditional lock with explicit recovery.
- `POST /pipeline/destroy-plans`: administrator only. Starts a fixed, allowlisted pipeline-only plan workflow and returns operation ID and exact proposed deletion list, including changes and warnings.
- `POST /pipeline/destroy-plans/{id}/confirm`: administrator only. Requires explicit confirmation referencing the immutable reviewed plan and state version; reject expired, stale, changed, or already-used plans.
- `GET /pipeline/operations/{id}`: operation status, audit trail, per-resource failures and remaining resources.

Use consistent error bodies: `{code, message, request_id, observed_at}`. Avoid returning secrets, signed credentials or raw unrestricted CloudWatch logs to public clients.

## Pipeline-only teardown control

Use a fixed, isolated deployment runner such as CodeBuild started by an authenticated backend, with a version-pinned, reviewed pipeline source and an allowlisted role. It reads only the pipeline state and writes its own operation logs. The dashboard role must not delete dashboard resources or modify its own policies. Use a separate pipeline deployment role with explicit boundaries and scope; deny writes to dashboard resources and state. Protect both state stores, use distinct keys and IAM policies, encryption, versioning, locking and backups. A dashboard-owned state backend cannot be destroyed by the pipeline runner.

The runner creates a destroy plan, stores it securely with state lineage/serial, source revision, hash, expiration and exact target list, and applies precisely that plan after confirmation. Require re-plan if state, source or approval changes. Plans and state can contain secrets. Do not expose arbitrary commands, backend configuration, credentials, Terraform targets or untrusted source selection to the API. Record administrator identity and outcome in an append-only audit destination. Versioned/nonempty buckets, object lock, retained logs, out-of-state objects and failed resource deletion must be explicitly reported; never silently purge data. An additional separately approved data-deletion process is needed if nonempty buckets must be removed.

## Interface and phases

The Analytics tab presents freshness, regional filters, KPIs, trend and ranking charts, accessible tables, loading and empty states. The Pipeline tab presents deployment availability separately from the execution timeline, latest run, quality, errors and an administrator-only single-run control. Destruction uses a separate preview-and-confirm flow listing resources and partial failure status.

1. Validate Project B state/backends and protect sensitive configuration. Acceptance: pipeline state remains untouched and Project A can plan without Project B deployed.
2. Build local frontend and typed mock API contracts. Acceptance: both tabs work responsively in not-deployed, loading, error and sample-data states without AWS credentials in the browser.
3. Add dashboard Terraform, authenticated read-only APIs and real manifest/monitoring integration. Acceptance: website remains reachable with pipeline absent and correctly distinguishes missing, unknown and ready.
4. Add administrator-only idempotent manual execution and progress. Acceptance: repeated submissions with the same key produce one execution and failures are represented accurately.
5. Implement and independently security-review the fixed destroy-plan workflow. Acceptance: exact resource preview, state-bound confirmation, no dashboard deletion authority, audit and partial failure handling. Test with an isolated disposable pipeline before production use.
6. Deploy dashboard first, then pipeline; verify execution and cleanup while dashboard remains available. Destroy Project A separately through its own Terraform root.

## Open decisions

Confirm the desired public versus authenticated access for analytics, AWS account and region, domain/TLS choice, how pipeline deployment status is reported when running Terraform locally, and the state backend and isolated cleanup-runner trust boundary. Exact AWS costs and account quotas depend on usage and region. No infrastructure is deployed by this design.
