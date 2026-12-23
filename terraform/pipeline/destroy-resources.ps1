# Review the destroy plan before allowing Terraform to remove managed resources.
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    Write-Host 'AWS identity used by your current CLI credentials:'
    aws sts get-caller-identity
    if ($LASTEXITCODE -ne 0) { throw 'AWS identity lookup failed.' }

    Write-Host 'Terraform workspace:'
    terraform workspace show
    if ($LASTEXITCODE -ne 0) { throw 'Unable to determine the Terraform workspace.' }

    Write-Host 'Creating a destroy plan. Review every resource below.'
    terraform plan -destroy '-out=destroy.tfplan'
    if ($LASTEXITCODE -ne 0) { throw 'Destroy planning failed. Nothing was deleted.' }

    Write-Warning 'This deletes resources in the displayed plan. Nonempty or versioned S3 buckets may remain and incur storage charges.'
    $confirmation = Read-Host 'Type DELETE to apply this destroy plan'
    if ($confirmation -cne 'DELETE') {
        Write-Host 'Cancelled. Nothing was deleted.'
        return
    }

    terraform apply destroy.tfplan
    if ($LASTEXITCODE -ne 0) { throw 'Destroy did not complete. Review the error and remaining Terraform state.' }
    Write-Host 'Terraform completed the destroy plan. Check AWS for remaining resources and S3 data.'
}
finally {
    Pop-Location
}
