. "$PSScriptRoot/Updater.ps1"
$passed = 0
function Case([string]$Name,[scriptblock]$Test) {
    & $Test
    $script:passed++
    Write-Output "PASS $Name"
}
function Equal($Actual,$Expected) {
    if ($Actual -cne $Expected) { throw "Expected [$Expected], got [$Actual]" }
}
function Blocked([scriptblock]$Action) {
    try { & $Action } catch { if ($_.Exception.Message -like 'BLOCKED:*') { return }; throw }
    throw 'Expected a blocked result'
}
$xml = '<Project><ItemGroup><PackageReference Include="Microsoft.Identity.Web" Version="3.1.0" /><PackageReference Include="Other" Version="3.1.0" /></ItemGroup></Project>'
$change = @(@{ id='Microsoft.Identity.Web'; current='3.1.0'; latest='4.10.0' })
Case 'discover direct identity references only' {
    $refs = @(Get-IdentityReferences $xml)
    Equal $refs.Count 1
    Equal $refs[0].Id $change[0].id
    Equal $refs[0].Current $change[0].current
}
Case 'latest stable is numeric and excludes previews' {
    Equal (Get-LatestStable @('4.9.9','4.10.0','5.0.0-rc.1')) '4.10.0'
    Blocked { Get-LatestStable @('5.0.0-rc.1') }
}
Case 'no-op and downgrade protection' {
    Equal (Get-Decision @(@{ current='4.0.0'; latest='4.0.0' }) $false) current
    Blocked { Get-Decision @(@{ current='4.0.0'; latest='3.0.0' }) $false }
}
Case 'overlap by changed or renamed manifest rather than PR title' {
    function Get-GitHubJson($Endpoint,[switch]$All) {
        if ($Endpoint -like '*/files?*') { return @{ filename='renamed'; status='renamed'; previous_filename='sample/app.csproj' } }
        @{ number=7; html_url='fixture' }
    }
    Equal (Test-Overlap fixture main 'sample/app.csproj') $true
    Equal (Test-Overlap fixture main 'other/app.csproj') $false
    Equal (Get-Decision $change $true) overlap
}
Case 'bounded edit, no collateral package or formatting changes' {
    Equal (Get-Decision $change $false) update
    Equal (Get-CandidateText $xml $change) ($xml.Replace('Web" Version="3.1.0','Web" Version="4.10.0'))
    Blocked { Get-CandidateText "$xml$xml" $change }
}
Case 'block unknown, floating or conditional dependency policies' {
    Blocked { Get-Decision @() $false }
    Blocked { Get-IdentityReferences ($xml.Replace('3.1.0','3.*')) }
    Blocked { Get-IdentityReferences ($xml.Replace('<ItemGroup>','<ItemGroup Condition="false">')) }
}
Case 'NuGet framework compatibility uses declared targets, not the runner runtime' {
    Equal (Test-PackageFramework 'net8.0' @('.NETStandard2.0','net9.0')) $true
    Equal (Test-PackageFramework 'net8.0' @('net9.0')) $false
    Equal (Test-PackageFramework 'net8.0' @()) $false
}
Case 'source evidence must tie the published package to the stable release commit' {
    $sha = '1' * 40
    function Invoke-RestMethod($Uri,$TimeoutSec) {
        if ($Uri.EndsWith('/index.json')) { return @{ versions=@('3.1.0','4.10.0') } }
        return @{ listed=$true }
    }
    function Invoke-WebRequest($Uri,$TimeoutSec) {
        @{Content="<package><metadata><id>Microsoft.Identity.Web</id><version>4.10.0</version><repository url='https://github.com/AzureAD/microsoft-identity-web.git' commit='$sha'/><dependencies><group targetFramework='net8.0'/></dependencies></metadata></package>"}
    }
    function Get-GitHubJson($Endpoint) {
        if ($Endpoint.Contains('/releases/')) { return @{ tag_name='4.10.0'; draft=$false; prerelease=$false } }
        return @{ object=@{ type='commit'; sha=$tagCommit } }
    }
    $tagCommit = $sha
    $ref = @(Get-IdentityReferences $xml)[0]
    Equal (Get-ReleaseEvidence $ref 'net8.0').latest '4.10.0'
    $tagCommit = '2' * 40
    Blocked { Get-ReleaseEvidence $ref 'net8.0' }
}
Case 'fork dispatch is opt-in and validator rejects a tampered candidate' {
    $scriptPath = Join-Path $PSScriptRoot 'Invoke-Updater.ps1'
    $fixture = Join-Path ([IO.Path]::GetTempPath()) "identity-updater-$([guid]::NewGuid())"
    $vars = 'GITHUB_REPOSITORY','GITHUB_EVENT_NAME','GITHUB_REF','GITHUB_SHA','FORK_TEST_REPOSITORY',
        'GITHUB_OUTPUT','GITHUB_STEP_SUMMARY','RUNNER_TEMP','EXPECTED_FINGERPRINT'
    $saved = @{}
    foreach ($key in $vars) { $saved[$key] = [Environment]::GetEnvironmentVariable($key) }
    New-Item -ItemType Directory $fixture | Out-Null
    Push-Location $fixture
    try {
        $env:GITHUB_REPOSITORY = 'hossnrabbit/ms-identity-docs-code-dotnet'
        $env:GITHUB_EVENT_NAME = 'workflow_dispatch'
        $env:GITHUB_REF = 'refs/heads/main'
        $env:FORK_TEST_REPOSITORY = ''
        Blocked { & $scriptPath -Phase plan -Sample console-cli }
        $env:FORK_TEST_REPOSITORY = $env:GITHUB_REPOSITORY
        $env:GITHUB_OUTPUT = Join-Path $fixture output
        $env:GITHUB_STEP_SUMMARY = Join-Path $fixture summary
        $env:RUNNER_TEMP = $fixture
        New-Item -ItemType Directory console-cli | Out-Null
        $project = Join-Path $fixture 'console-cli/cli.csproj'
        $original = $xml.Replace('<ItemGroup>','<PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup><ItemGroup>')
        [IO.File]::WriteAllText($project,$original)
        git init -q
        git add .
        git -c user.name=fixture -c user.email=fixture@example.invalid commit -qm fixture
        if ($LASTEXITCODE) { throw 'Fixture initialization failed' }
        $env:GITHUB_SHA = git rev-parse HEAD
        $sha = '1' * 40
        function gh {
            $endpoint = $args[1]
            if ($endpoint.Contains('pulls?')) { return '[[]]' }
            if ($endpoint.EndsWith('/git/ref/heads/main')) { return "{`"object`":{`"sha`":`"$env:GITHUB_SHA`"}}" }
            if ($endpoint.Contains('/releases/')) { return '{"tag_name":"4.10.0","draft":false,"prerelease":false}' }
            if ($endpoint.Contains('/git/ref/tags/')) { return "{`"object`":{`"sha`":`"$sha`",`"type`":`"commit`"}}" }
            if ($endpoint -eq "repos/$env:GITHUB_REPOSITORY") { return '{"default_branch":"main"}' }
            throw "Unexpected fixture API $endpoint"
        }
        function Invoke-RestMethod($Uri,$TimeoutSec) {
            if ($Uri.EndsWith('/index.json')) { return @{ versions=@('4.10.0') } }
            @{ listed=$true }
        }
        function Invoke-WebRequest($Uri,$TimeoutSec) {
            @{Content="<package><metadata><id>Microsoft.Identity.Web</id><version>4.10.0</version><repository url='https://github.com/AzureAD/microsoft-identity-web' commit='$sha'/><dependencies><group targetFramework='net8.0'/></dependencies></metadata></package>"}
        }
        & $scriptPath -Phase plan -Sample console-cli
        $out = ConvertFrom-StringData (Get-Content $env:GITHUB_OUTPUT -Raw)
        Equal $out.decision update
        Equal $out.sdk '8.0.x'
        $env:EXPECTED_FINGERPRINT = $out.fingerprint
        & $scriptPath -Phase implement -Sample console-cli
        & $scriptPath -Phase verify -Sample console-cli
        Equal ([IO.File]::ReadAllText($project)) (Get-CandidateText $original $change)
        [IO.File]::WriteAllText($project,$original)
        Add-Content (Join-Path $fixture 'candidate/manifest') '<Injected/>'
        Blocked { & $scriptPath -Phase verify -Sample console-cli }
        Equal ([IO.File]::ReadAllText($project)) $original
    } finally {
        Pop-Location
        foreach ($key in $vars) { [Environment]::SetEnvironmentVariable($key,$saved[$key]) }
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
if ($passed -ne 9) { throw "Expected nine scenarios, got $passed" }
Write-Output "$passed offline updater scenarios passed."
