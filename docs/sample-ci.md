# Sample CI

[Sample CI](../.github/workflows/sample-ci.yml) checks out the **PR head SHA**, not a merge preview. It uses read-only repository access, does not persist checkout credentials, and needs no Entra registrations, Graph permission, GitHub App key, signing certificate, or device. Do not convert it to `pull_request_target`. NuGet restore and workload installation need public network access; the tests themselves need no external service.

## Scenario inventory

Each row is a separate required job, not a solution-wide build. Paths below are relative to the repository root. **B** = `dotnet build <project> -c Release`; **T** = `dotnet test tests/<suite>/<suite>.Tests.csproj -c Release`. The last column describes what a *real* run would additionally need, not a CI prerequisite. All direct packages listed come from **nuget.org**; a floating version is intentional in the existing sample. `MSAL` = `Microsoft.Identity.Client`; `IdWeb` = `Microsoft.Identity.Web`; suffixes following `IdWeb` denote packages under that same prefix.

| Sample/project | Direct identity package(s) | Target / CI runner | PR command, expected behavior and coverage | Additional resources for real behavior |
|---|---|---|---|---|
| `console-cli/cli.csproj` | MSAL 4.64.0 | .NET 8 / Linux | B: compile device-code Graph client; no sign-in | Public client, user, delegated Graph `User.Read` |
| `console-daemon/Cli.csproj` | IdWeb.TokenCache 3.1.0 (MSAL is transitive) | .NET 8 / Linux | B: compile app-only Graph client; live is a separate protected check | Confidential client, own application object, approved Graph application access |
| `desktop-winforms/MsalExample.csproj` | MSAL 4.* | .NET 8 Windows / VS 2022 image | B: compile WinForms sign-in/Graph UI | Desktop session, public client and user |
| `desktop-wpf/MsalExample.csproj` | MSAL 4.* | .NET 8 Windows / VS 2022 image | B: compile WPF sign-in/Graph UI | Desktop session, public client and user |
| `desktop-winui/WinUIApp.csproj` | MSAL 4.* | .NET 8 Windows 10.0.17763 / VS 2022 image | Full MSBuild `-restore -t:Build -p:Platform=x64`: compile XAML; no signed-package or UI test | WinUI tooling, installed app, public client and user |
| `xplat-maui/XPlat.csproj` | MSAL 4.38.0 | .NET 6 Android / Windows | `dotnet workload install maui-android`; `dotnet build -f net6.0-android -c Debug`: Android compilation only | JDK 11, Android SDK; device/emulator, redirect registration and user for sign-in |
| `spa-blazor-wasm/BlazorWasm.csproj` | Microsoft.Authentication.WebAssembly.Msal 8.* | .NET 8 WASM / Linux host | B: compile browser app and auth integration; no browser test | Browser, SPA registration/redirect and user |
| `web-app-aspnet/WebApp.csproj` | IdWeb, .UI, .DownstreamApi 3.8.0 | ASP.NET Core 8 / Linux | B: compile web sign-in and downstream API configuration | Confidential web app registration, callback and Graph permissions |
| `web-app-blazor-server/BlazorServerWebApp.csproj` | IdWeb, .UI, .DownstreamApi 3.1.0 | ASP.NET Core 8 / Linux | B: compile server-side Blazor sign-in/Graph example | Confidential web app registration, callback and user |
| `web-api/Api.csproj` | IdWeb 3.7.1 | ASP.NET Core 9 / Linux | B + T `Forecast`: actual `/weatherforecast` HTTP endpoint returns 401 anonymous, 403 wrong role, 200/five forecasts for `Forecast.Read`; **mock authentication** | Resource registration exposing app role; authorized caller |
| `web-api-azure-function/Api.csproj` | None; Microsoft.NET.Sdk.Functions 4.4.0, host Easy Auth | Functions v4 in-process / .NET 8 Linux | B + T `Greeting`: invoke **actual** function; accept exact scope in a list, reject near-match, role-only and missing claims | Configured Easy Auth function, API scope and authorized client |
| `web-api-obo-client/Api.csproj` | IdWeb, .DownstreamApi 3.1.0 | ASP.NET Core 8 / Linux | B: compile `/api/application` Graph **app-only** call (not user OBO) | Confidential client with approved Graph application permissions |
| `web-api-obo-user/Api.csproj` | IdWeb, .DownstreamApi 3.1.0 | ASP.NET Core 8 / Linux | B: compile `/api/me` delegated downstream call | Authorized caller, middle-tier credential and delegated Graph consent |

Use the [scenario runner](../build/ci/Invoke-Sample.ps1) from the repo root to reproduce CI build flags and the required test-count checks:

```powershell
./build/ci/Invoke-Sample.ps1 -Project web-api/Api.csproj -Sdk 9.0.321
pwsh -NoProfile -File maintenance/Test-Updater.ps1
```

Select the exact SDK in the workflow matrix (`global.json` with `rollForward: disable` in a disposable checkout, or an isolated SDK installation). Installing an SDK alongside newer versions alone does **not** select it. Windows uses the `windows-2022` image, Linux `ubuntu-22.04`; keep the .NET 6 and 9 scenarios until maintainers explicitly approve target migration. WinUI uses full VS MSBuild with the legacy RID graph for its Windows App SDK package. MAUI's extra Windows TFM is conditional on **full** MSBuild and intentionally not claimed by the Android CLI build; interactive Windows/mobile runs are deferred pending approved infrastructure. Mac/iOS files are not target frameworks in this project. Compilation never validates sign-in, token acquisition, device behavior or Graph access.

Every matrix leg retains its own JSON result for seven days, including on failure. Look for its commit, failed phase, exit code, recognized diagnostic codes and native test counters. Raw console output, TRX attachments, binlogs and environment/config dumps are not published. Re-run the failing native command locally for full diagnostics. Missing results, zero/fewer-than-required cases, skipped cases and failed tests fail a required native suite. The separate offline updater job runs its own fail-closed test runner, independent of sample builds.

The original repository had per-project entry points and setup READMEs, no solution, test runner, package lockfiles or Actions workflows; existing Dependabot configuration is unchanged. Design reference: [protected sample pipeline at `6d7240e`](https://github.com/Azure-Samples/active-directory-aspnetcore-webapp-openidconnect-v2/blob/6d7240ee0aebf52c260a26e65c6d212d643468f1/build/azure-pipelines-sample-e2e.yml). Check the actual run on the intended PR SHA before reporting PASS; configuration alone does not establish a successful hosted or live run.
