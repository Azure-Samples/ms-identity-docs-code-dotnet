$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/HeadGuard.ps1"
$repo = 'example/lab'
$sha = 'a' * 40
$tests = 0
function New-Pull {
    @{ state='open'; number=7; head=@{sha=$sha; repo=@{full_name=$repo}};
       base=@{ref='main'; repo=@{full_name=$repo}} }
}
function Expect-Rejection([scriptblock]$action) {
    try { & $action } catch { return }
    throw 'Unsafe input passed the live guard.'
}
Assert-LiveHead (New-Pull) $repo $sha '7'
$tests++
foreach ($change in @(
    { $pull.head.sha = 'b' * 40 }, { $pull.head.repo.full_name = 'fork/lab' },
    { $pull.base.repo.full_name = 'other/lab' }, { $pull.base.ref = 'feature' },
    { $pull.state = 'closed' }, { $pull.number = 8 }, { $pull.head.repo = $null }
)) {
    $pull = New-Pull
    & $change
    Expect-Rejection { Assert-LiveHead $pull $repo $sha '7' }
    $tests++
}
Expect-Rejection { Assert-LiveInputs '7/merge' $sha }
Expect-Rejection { Assert-LiveInputs '7' "$sha`n" }
$tests += 2
function New-Review {
    @{state='APPROVED'; commit_id=$sha; author_association='MEMBER'; user=@{id=9; type='User'}}
}
Assert-LiveReview @((New-Review)) 1 $sha
$tests++
foreach ($change in @(
    { $review.commit_id = 'b' * 40 }, { $review.author_association = 'NONE' },
    { $review.user.id = 1 }, { $review.user.type = 'Bot' }, { $review.state = 'COMMENTED' }
)) {
    $review = New-Review
    & $change
    Expect-Rejection { Assert-LiveReview @($review) 1 $sha }
    $tests++
}
foreach ($state in 'CHANGES_REQUESTED','DISMISSED') {
    $later = New-Review
    $later.state = $state
    Expect-Rejection { Assert-LiveReview @((New-Review),$later) 1 $sha }
    $tests++
}
Write-Output "PASS: $tests offline live-head guard cases."
