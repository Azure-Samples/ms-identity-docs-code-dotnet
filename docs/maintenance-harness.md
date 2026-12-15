# Maintaining the documentation samples

[Scenario inventory and PR checks](sample-ci.md) | [Protected live lab](live-lab.md)

The inventory baseline is upstream `main` at `d75bbe8ffbd694fde9b560d61491e7e4476c41d1`.
It had thirteen separate projects, daily NuGet Dependabot configuration, and no tracked
Actions workflow, solution, test project, package lock, SDK pin, or lab bootstrap.
Keep existing Dependabot and hosted checks. Design references inspected at
[`6d7240e`](https://github.com/Azure-Samples/active-directory-aspnetcore-webapp-openidconnect-v2/tree/6d7240ee0aebf52c260a26e65c6d212d643468f1):
[harness](https://github.com/Azure-Samples/active-directory-aspnetcore-webapp-openidconnect-v2/blob/6d7240ee0aebf52c260a26e65c6d212d643468f1/docs/maintenance-harness.md),
[publisher](https://github.com/Azure-Samples/active-directory-aspnetcore-webapp-openidconnect-v2/blob/6d7240ee0aebf52c260a26e65c6d212d643468f1/.github/workflows/maintenance-update.yml),
[pipeline](https://github.com/Azure-Samples/active-directory-aspnetcore-webapp-openidconnect-v2/blob/6d7240ee0aebf52c260a26e65c6d212d643468f1/build/azure-pipelines-sample-e2e.yml).

## One dispatch, at most one draft

Dispatch **Maintain direct identity packages** on `main`, choosing one sample.
The scope is fixed-version, direct Microsoft.Identity.Client or Microsoft.Identity.Web
family references. MSAL used transitively by the daemon is not independently pinned.
Desktop floating versions have no fixed old version; the WASM adapter is a separate
ASP.NET Core family; Functions uses platform Easy Auth; MAUI needs device workloads.
They are not rewritten. Newly introduced lockfiles, TFMs and unrecognized version
formats require a maintainer decision rather than a guessed edit.

1. A read-only job checks the exact base and paginates open PR files (including renames)
   before touching the feed. Even an unrelated edit of the same manifest suppresses an
   update. Otherwise it compares direct references with numeric stable NuGet.org versions,
   verifies listing, package metadata, source repository/commit against the non-preview
   GitHub release tag, and uses the SDK's NuGet compatibility rules on declared groups.
   Missing evidence or no compatible group blocks; it does not select an older candidate.
2. The implementer reproduces the plan and emits only one manifest. On a fresh runner,
   the validator regenerates the expected bytes from the base, compares hashes and evidence,
   then restores and compiles the candidate on the declared .NET line. The validation
   artifact cannot supply a path, executable, workflow, PR body or publish destination.
   Successful compilation is not proof of sign-in. There is no test-repair loop.
3. The protected publisher uses trusted dispatch-SHA code and recreates the validated bytes;
   it never consumes a candidate checkout, runs MSBuild, or executes package code. It checks
   the installation identity, current base SHA and overlapping PRs again before push.
   The branch must be new. A race or failed PR creation is a human follow-up, not a forced
   update of an existing branch. Only the installation token can push/open a draft.
4. Review exact-head checks and evidence before deciding what to do. A framework drop needs
   a **separate reviewed migration** citing the release/source and covering affected sample,
   test, runner and documentation targets. Never bypass a blocked build by dropping a TFM.

Offline: `pwsh -NoProfile -File maintenance/Test-Updater.ps1` (PowerShell 7, .NET SDK).
Online operations require GitHub CLI and GitHub/NuGet.org network access. The workflow
summary logs package/release coordinates, the source commit and dispatch SHA; step
failures remain failures. No credentials or real tokens are offline test fixtures.

## Owner configuration before enabling publication

- Protect the default branch and changes to Actions/scripts. Create the `maintenance-publisher`
  environment **before** dispatch, with required independent reviewers and deployment branch
  restriction `main`. Never place its signing key in a repository-wide secret accessible
  to other workflows. Do not approve a rerun against an obsolete or unreviewed revision.
- The upstream App owner verifies `id4s-sample-maintenance-automation` is installed on
  **this repository** (selected repositories), and grants only metadata read, contents write
  and pull requests write. Configure environment variable `MAINTENANCE_APP_CLIENT_ID` and
  secret `MAINTENANCE_APP_PRIVATE_KEY` through approved storage; rotate/revoke at the App.
  Do not paste credentials into issues, PRs, run logs, or this repository. A successful
  scoped mint and expected App slug are required at runtime; CLI lookup denial is not
  proof of installation. No PAT, App Actions permission, or `GITHUB_TOKEN` push fallback.
- The generated same-repo draft should trigger credential-free PR CI through the App push
  and PR events. No explicit dispatch is required. Configure the separate live integration
  and protected resources as described in the lab guide. An absent, skipped, pending or
  wrong-SHA check does not satisfy the live requirement.

## Fork acceptance procedure

First push the implementation **topic branch** to the authorized fork and open a draft
upstream. Record its full head SHA; do not merge. No fork default-branch rewrite or
secret setup is part of opening that draft.

1. A fork maintainer reviews the implementation, reconciles any existing fork-only work,
   and records a trusted fork `main` containing the reviewed revision (`git merge-base
   --is-ancestor <reviewed-head> <fork-base>`, or document reviewed cherry-pick equivalence).
   Never dispatch against the implementation PR or promote it to trusted yourself.
2. The only test destination is `hossnrabbit/ms-identity-docs-code-dotnet`. Opt in there
   with `MAINTENANCE_FORK_TEST_REPOSITORY` equal to that full name. Use the same environment
   restrictions and secret **names**, but an independent fork-only App
   `hossnrabbit-sample-maintenance-test`, installation, private key, and approved fork lab.
   A different key on an App with upstream access is **not** an isolated fork credential.
   Neither token issuance nor publication accepts an input repository.
3. On a reviewed fork-only baseline pin an eligible sample to its latest verified stable
   versions: expect `current`, no new branch/PR. Then use an approved, controlled older
   fixed version of the same sample with no overlapping PR, without changing its runtime.
   Dispatch: expect a validated one-manifest change, a second draft with fork base/head
   and App author. Redispatch with it open: expect `overlap` and no new branch/PR.
4. For each run record base, generated head, run URL, PR URL, actor and final GitHub
   check/status conclusions on **that exact SHA** in the implementation draft. Include
   build, functional, protected live, and a controlled terminal failure to confirm routing.
   Label each PASS, FAIL, BLOCKED or NOT RUN. Never treat a skipped deployment as success.
5. Close/delete only test-owned disposable PRs/branches/resources after recording evidence.
   Missing approvals, isolation, credentials, lab or integration block the corresponding
   leg; leave the draft unmerged and update it with the specific owner action required.
