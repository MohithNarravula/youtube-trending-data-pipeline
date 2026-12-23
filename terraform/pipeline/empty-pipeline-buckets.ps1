param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^\d{12}$')]
    [string]$AccountId,
    [string]$Region = 'us-east-2'
)
$ErrorActionPreference = 'Stop'
$account = $AccountId
$region = $Region
$actualAccount = (aws sts get-caller-identity --query Account --output text).Trim()
if ($LASTEXITCODE -ne 0 -or $actualAccount -ne $account) { throw 'Unexpected AWS account; stopping.' }
$bucketJson = terraform -chdir="$PSScriptRoot" output -json bucket_names
if ($LASTEXITCODE -ne 0) { throw 'Unable to obtain pipeline buckets from Terraform state; stopping.' }
$bucketMap = $bucketJson | Out-String | ConvertFrom-Json
$buckets = @($bucketMap.bronze, $bucketMap.silver, $bucketMap.gold, $bucketMap.script)
if (@($buckets | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0 -or @($buckets | Select-Object -Unique).Count -ne 4) {
    throw 'Expected four distinct bucket names in Terraform output; stopping.'
}
foreach ($bucket in $buckets) {
    $raw = aws s3api list-object-versions --bucket $bucket --expected-bucket-owner $account --region $region --output json
    if ($LASTEXITCODE -ne 0) { throw "Could not list versions for $bucket" }
    $listing = $raw | Out-String | ConvertFrom-Json
    $objects = @(@($listing.Versions) + @($listing.DeleteMarkers) | Where-Object { $null -ne $_ } | ForEach-Object { @{ Key = $_.Key; VersionId = $_.VersionId } })
    Write-Host "Removing $($objects.Count) versions and delete markers from $bucket"
    for ($offset = 0; $offset -lt $objects.Count; $offset += 1000) {
        $last = [Math]::Min($offset + 999, $objects.Count - 1)
        $payload = @{ Objects = @($objects[$offset..$last]); Quiet = $true } | ConvertTo-Json -Depth 6 -Compress
        $tempFile = New-TemporaryFile
        try {
            [IO.File]::WriteAllText($tempFile.FullName, $payload, [Text.UTF8Encoding]::new($false))
            $response = aws s3api delete-objects --bucket $bucket --expected-bucket-owner $account --region $region --delete "file://$($tempFile.FullName)" --output json
            if ($LASTEXITCODE -ne 0) { throw "Delete request failed for $bucket" }
            $parsed = $response | Out-String | ConvertFrom-Json
            if (@($parsed.Errors).Where({ $null -ne $_ }).Count -gt 0) { throw "Some objects could not be removed from $bucket; inspect AWS before continuing." }
        } finally { Remove-Item -LiteralPath $tempFile.FullName -Force }
    }
    $remaining = aws s3api list-object-versions --bucket $bucket --expected-bucket-owner $account --region $region --output json
    if ($LASTEXITCODE -ne 0) { throw "Could not verify $bucket" }
    $check = $remaining | Out-String | ConvertFrom-Json
    if (@($check.Versions).Where({ $null -ne $_ }).Count -or @($check.DeleteMarkers).Where({ $null -ne $_ }).Count) { throw "Versions remain in $bucket; stopping." }
    Write-Host "Verified empty: $bucket"
}
