$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# Only these projects have fixed direct MSAL/IdWeb references and a supported build runner.
$projects = @{
    'console-cli' = 'cli.csproj'; 'console-daemon' = 'Cli.csproj'
    'web-api' = 'Api.csproj'; 'web-api-obo-client' = 'Api.csproj'; 'web-api-obo-user' = 'Api.csproj'
    'web-app-aspnet' = 'WebApp.csproj'; 'web-app-blazor-server' = 'BlazorServerWebApp.csproj'
}

function Get-IdentityReferences([string]$Text) {
    $xml = [xml]$Text
    foreach ($ref in $xml.SelectNodes('/Project/ItemGroup/PackageReference')) {
        $id = $ref.GetAttribute('Include')
        if ($id -notmatch '^Microsoft\.Identity\.(Client$|Web($|\.))') { continue }
        $version = $ref.GetAttribute('Version')
        if ($version -notmatch '^\d+\.\d+\.\d+$' -or $ref.HasAttribute('Condition') -or
            $ref.ParentNode.HasAttribute('Condition')) { throw "BLOCKED: unsupported reference $id ($version)" }
        [pscustomobject]@{ Id = $id; Current = $version }
    }
}

function Get-LatestStable([string[]]$Versions) {
    $stable = @($Versions | Where-Object { $_ -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_ })
    if (!$stable.Count) { throw 'BLOCKED: feed contains no supported stable version' }
    if ($Versions -match '^\d+\.\d+\.\d+\.\d+$') { throw 'BLOCKED: four-part version requires review' }
    $stable[-1]
}

function Test-PackageFramework([string]$Target, [string[]]$Groups) {
    if (-not ('NuGet.Frameworks.NuGetFramework' -as [type])) {
        $sdk = @(dotnet --list-sdks)[-1]
        if ($sdk -notmatch '^(\S+) \[([^\]]+)\]$') { throw 'BLOCKED: NuGet framework compatibility service unavailable' }
        Add-Type -Path (Join-Path $Matches[2] $Matches[1] 'NuGet.Frameworks.dll')
    }
    $framework = [NuGet.Frameworks.NuGetFramework]::Parse($Target)
    foreach ($group in $Groups) {
        if (!$group) { continue }
        $candidate = [NuGet.Frameworks.NuGetFramework]::Parse($group)
        if (!$candidate.IsUnsupported -and [NuGet.Frameworks.DefaultCompatibilityProvider]::Instance.IsCompatible($framework,$candidate)) { return $true }
    }
    return $false
}

function Get-ReleaseEvidence($Ref,[string]$Target) {
    $id = $Ref.Id.ToLowerInvariant()
    $source = if ($id -eq 'microsoft.identity.client') {
        'AzureAD/microsoft-authentication-library-for-dotnet'
    } else { 'AzureAD/microsoft-identity-web' }
    $flat = "https://api.nuget.org/v3-flatcontainer/$id"
    $version = Get-LatestStable (Invoke-RestMethod "$flat/index.json" -TimeoutSec 30).versions
    $registration = Invoke-RestMethod "https://api.nuget.org/v3/registration5-gz-semver2/$id/$version.json" -TimeoutSec 30
    if ($registration.listed -ne $true) { throw "BLOCKED: $id $version is not listed" }
    $nuspec = "$flat/$version/$id.nuspec"
    $content = (Invoke-WebRequest $nuspec -TimeoutSec 30).Content
    if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }
    $xml = [xml]$content
    $metadata = $xml.package.metadata
    $commit = $metadata.repository.commit
    if ($metadata.id -ne $id -or $metadata.version -ne $version -or
        ($metadata.repository.url.TrimEnd('/') -replace '\.git$','') -ne "https://github.com/$source" -or
        $commit -notmatch '^[0-9a-f]{40}$') { throw "BLOCKED: unverified NuGet source for $id" }
    $groups = @($xml.SelectNodes("//*[local-name()='dependencies']/*[local-name()='group']/@targetFramework") | ForEach-Object Value)
    if (!(Test-PackageFramework $Target $groups)) { throw "BLOCKED: no compatible dependency group for $id on $Target; runtime migration requires review" }
    $release = Get-GitHubJson "repos/$source/releases/tags/$version"
    $tag = (Get-GitHubJson "repos/$source/git/ref/tags/$version").object
    if ($tag.type -eq 'tag') { $tag = (Get-GitHubJson "repos/$source/git/tags/$($tag.sha)").object }
    if ($tag.type -ne 'commit' -or $tag.sha -ne $commit -or $release.tag_name -cne $version -or
        $release.draft -or $release.prerelease) { throw "BLOCKED: $id release does not match package commit" }
    [ordered]@{ id = $Ref.Id; current = $Ref.Current; latest = $version; nuspec = $nuspec
        release = "https://github.com/$source/releases/tag/$version"; commit = $commit }
}

function Get-GitHubJson([string]$Endpoint, [switch]$All) {
    $argsList = @('api', $Endpoint)
    if ($All) { $argsList += '--paginate', '--slurp' }
    $response = & gh @argsList
    if ($LASTEXITCODE) { throw "BLOCKED: GitHub lookup failed ($Endpoint)" }
    $json = ConvertFrom-Json -InputObject ($response -join "`n") -NoEnumerate
    if ($All) { foreach ($page in $json) { foreach ($item in $page) { $item } } }
    else { return $json }
}

function Test-Overlap([string]$Repo, [string]$Base, [string]$Path) {
    foreach ($pr in (Get-GitHubJson "repos/$Repo/pulls?state=open&base=$Base&per_page=100" -All)) {
        $files = @(Get-GitHubJson "repos/$Repo/pulls/$($pr.number)/files?per_page=100" -All)
        if ($files.Count -ge 3000) { throw 'BLOCKED: GitHub PR file list may be truncated' }
        foreach ($file in $files) {
            if ($file.filename -ceq $Path -or ($file.status -eq 'renamed' -and $file.previous_filename -ceq $Path)) {
                Write-Host "Overlapping PR: $($pr.html_url)"
                return $true
            }
        }
    }
    return $false
}

function Get-Decision($Evidence, [bool]$Overlap) {
    if (!$Evidence.Count) { throw 'BLOCKED: no direct identity references' }
    if ($Overlap) { return 'overlap' }
    $changed = $false
    foreach ($item in $Evidence) {
        if ([version]$item.latest -lt [version]$item.current) { throw 'BLOCKED: downgrade' }
        if ($item.latest -ne $item.current) { $changed = $true }
    }
    if ($changed) { return 'update' }
    return 'current'
}

function Get-CandidateText([string]$Text, $Evidence) {
    foreach ($item in $Evidence) {
        $old = '<PackageReference Include="{0}" Version="{1}"' -f $item.id,$item.current
        if ([regex]::Matches($Text, [regex]::Escape($old)).Count -ne 1) { throw "BLOCKED: ambiguous edit for $($item.id)" }
        $Text = $Text.Replace($old, ('<PackageReference Include="{0}" Version="{1}"' -f $item.id,$item.latest))
    }
    return $Text
}

function Get-Digest([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}
