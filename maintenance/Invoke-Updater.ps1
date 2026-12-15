param(
    [Parameter(Mandatory)][ValidateSet('plan','implement','verify','prepare')][string]$Phase,
    [Parameter(Mandatory)][string]$Sample
)
. "$PSScriptRoot/Updater.ps1"

$repo = $env:GITHUB_REPOSITORY
$fork = 'hossnrabbit/ms-identity-docs-code-dotnet'
if ($repo -cnotin @('Azure-Samples/ms-identity-docs-code-dotnet',$fork) -or
    $env:GITHUB_EVENT_NAME -ne 'workflow_dispatch' -or $env:GITHUB_REF -cne 'refs/heads/main' -or
    ($repo -ceq $fork -and $env:FORK_TEST_REPOSITORY -cne $fork)) { throw 'BLOCKED: untrusted dispatch' }
if ((Get-GitHubJson "repos/$repo").default_branch -cne 'main' -or
    (Get-GitHubJson "repos/$repo/git/ref/heads/main").object.sha -cne $env:GITHUB_SHA -or
    (git rev-parse HEAD) -cne $env:GITHUB_SHA) { throw 'BLOCKED: base changed' }
if (!$projects.ContainsKey($Sample)) { throw 'BLOCKED: sample not eligible' }
$path = "$Sample/$($projects[$Sample])"
if (Test-Path "$Sample/packages.lock.json") { throw 'BLOCKED: lockfile requires reviewed updater support' }
$text = [IO.File]::ReadAllText((Resolve-Path $path))
$tfm = if ($Sample -ceq 'web-api') { 'net9.0' } else { 'net8.0' }
$xml = [xml]$text
if (@($xml.SelectNodes('//TargetFramework|//TargetFrameworks')).Count -ne 1 -or
    $xml.SelectSingleNode('//TargetFramework').InnerText -cne $tfm) { throw 'BLOCKED: runtime migration requires review' }
$overlap = Test-Overlap $repo main $path
if ($overlap) {
    if ($Phase -ne 'plan') { throw 'BLOCKED: overlapping PR appeared after planning' }
    'decision=overlap' >> $env:GITHUB_OUTPUT
    return
}
$evidence = @(foreach ($ref in Get-IdentityReferences $text) { Get-ReleaseEvidence $ref $tfm })
$decision = Get-Decision $evidence $false
$candidate = Get-CandidateText $text $evidence
$bytes = [Text.Encoding]::UTF8.GetBytes($candidate)
$digest = Get-Digest $bytes
$report = ConvertTo-Json -InputObject $evidence -Depth 4 -Compress
$fingerprint = Get-Digest ([Text.Encoding]::UTF8.GetBytes("$path|$tfm|$env:GITHUB_SHA|$digest|$report"))
Write-Host "$Sample ($tfm): $decision`n$report"
"$Sample ($tfm): **$decision** at $env:GITHUB_SHA`n`n``````json`n$report`n``````" >> $env:GITHUB_STEP_SUMMARY
if ($Phase -eq 'plan') {
    "decision=$decision","fingerprint=$fingerprint","path=$path","sdk=$($tfm.Substring(3)).x" >> $env:GITHUB_OUTPUT
    return
}
if ($decision -ne 'update' -or $env:EXPECTED_FINGERPRINT -cne $fingerprint) { throw 'BLOCKED: plan changed' }
if ($Phase -eq 'verify') {
    $actual = [IO.File]::ReadAllBytes("$env:RUNNER_TEMP/candidate/manifest")
    if ((Get-Digest $actual) -cne $digest) { throw 'BLOCKED: candidate differs from expected single-file edit' }
    [IO.File]::WriteAllBytes((Resolve-Path $path), $actual)
} elseif ($Phase -eq 'implement') {
    $dir = New-Item -ItemType Directory -Path "$env:RUNNER_TEMP/candidate"
    [IO.File]::WriteAllBytes("$dir/manifest", $bytes)
} else {
    # Reconstruct the verified bytes from trusted inputs; never checkout a candidate or run its build here.
    [IO.File]::WriteAllBytes((Resolve-Path $path), $bytes)
    $branch = "maintenance/$Sample-$($digest.Substring(0,12))"
    git switch -c $branch
    if ($LASTEXITCODE) { throw 'Cannot create candidate branch' }
    git add -- $path
    if ($LASTEXITCODE -or (git diff --cached --name-only) -cne $path) { throw 'Unexpected staged paths' }
    $app = if ($repo -ceq $fork) { 'hossnrabbit-sample-maintenance-test' } else { 'id4s-sample-maintenance-automation' }
    git -c "user.name=$app[bot]" -c "user.email=$app[bot]@users.noreply.github.com" commit -m "Update direct identity dependencies in $Sample"
    if ($LASTEXITCODE) { throw 'Cannot commit candidate' }
    $body = [IO.File]::ReadAllText((Resolve-Path '.github/PULL_REQUEST_TEMPLATE.md'))
    $body = $body.Replace('* ...', "* Update only $path; preserve $tfm.").Replace('[ ] No','[x] No').Replace('[ ] Other...', '[x] Other...')
    $body = $body.Replace('[repo-address]',"https://github.com/$repo.git").Replace('[repo-name]',$repo.Split('/')[1]).Replace('[branch-name]',$branch).Replace('npm install',"dotnet restore $path")
    $body += "`nValidated restore/build of $path on $tfm. Review per-scenario PR checks separately.`n`nBase: $env:GITHUB_SHA`n`n``````json`n$report`n```````n"
    [IO.File]::WriteAllText("$env:RUNNER_TEMP/body.md",$body)
    "branch=$branch" >> $env:GITHUB_OUTPUT
}
