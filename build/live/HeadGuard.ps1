$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-LiveInputs {
    param([string]$Number, [string]$Sha)
    if ($Number -cnotmatch '\A[1-9][0-9]{0,9}\z' -or $Sha -cnotmatch '\A[0-9a-f]{40}\z') {
        throw 'A positive PR number and a full lowercase commit SHA are required.'
    }
}

function Assert-LiveHead {
    param($Pull, [string]$Repository, [string]$Sha, [string]$Number)
    Assert-LiveInputs $Number $Sha
    if ($Pull.state -cne 'open' -or [string]$Pull.number -cne $Number -or
        $Pull.head.repo.full_name -ne $Repository -or $Pull.base.repo.full_name -ne $Repository -or
        $Pull.base.ref -cne 'main' -or $Pull.head.sha -cne $Sha) {
        throw 'Not the specified open same-repository PR head targeting main.'
    }
}

function Assert-LiveReview {
    param($Reviews, [long]$AuthorId, [string]$Sha)
    # GitHub returns reviews chronologically. A comment-only review doesn't change
    # the reviewer's decision; a dismissal or later change request does.
    $decisions = @{}
    foreach ($review in $Reviews) {
        if ($review.state -in 'APPROVED','CHANGES_REQUESTED','DISMISSED') {
            $decisions[[string]$review.user.id] = $review
        }
    }
    $approved = $false
    foreach ($review in $decisions.Values) {
        if ($review.author_association -notin 'MEMBER','OWNER','COLLABORATOR') { continue }
        if ($review.state -eq 'CHANGES_REQUESTED') { throw 'Outstanding change request.' }
        if ($review.state -eq 'APPROVED' -and $review.commit_id -ceq $Sha -and
            $review.user.type -ceq 'User' -and $review.user.id -ne $AuthorId) { $approved = $true }
    }
    if (!$approved) { throw 'Missing independent approval on this exact commit.' }
}

function Confirm-LiveHead {
    Assert-LiveInputs $env:REVIEWED_PR $env:REVIEWED_SHA
    # Do not derive the trusted repository from candidate/queue inputs.
    $repository = 'Azure-Samples/ms-identity-docs-code-dotnet'
    if ($env:BUILD_REPOSITORY_NAME -ne $repository -or $env:BUILD_SOURCEBRANCH -cne 'refs/heads/main' -or
        $env:BUILD_REASON -cne 'Manual') { throw 'Untrusted control revision or run reason.' }
    $api = "https://api.github.com/repos/$repository/pulls/$($env:REVIEWED_PR)"
    $options = @{ Headers = @{ 'User-Agent' = 'identity-daemon-live'; Accept = 'application/vnd.github+json' };
        TimeoutSec = 20; MaximumRedirection = 0 }
    $pull = Invoke-RestMethod -Uri $api @options
    Assert-LiveHead $pull $repository $env:REVIEWED_SHA $env:REVIEWED_PR
    $reviews = Invoke-RestMethod -Uri "$api/reviews?per_page=100" @options -ResponseHeadersVariable headers
    if ($headers['Link'] -match 'rel="next"') { throw 'Review history exceeds guard limit.' }
    Assert-LiveReview $reviews $pull.user.id $env:REVIEWED_SHA
    return $repository
}
