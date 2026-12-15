using Microsoft.Identity.Client;
using Microsoft.Identity.Web;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Encodings.Web;
using System.Text.Json;

var verifySelf = args is ["--verify-self"];
if (!verifySelf && args.Length != 0)
{
    Console.Error.WriteLine("Usage: Cli [--verify-self]");
    return 1;
}

var config = new {
    Authority = "https://login.microsoftonline.com/Enter the tenant ID obtained from the Microsoft Entra admin center",
    ClientId = "Enter the client ID obtained from the Microsoft Entra admin center",
    ClientSecret = "Enter the client secret value obtained from the Microsoft Entra admin center",
    ClientObjectId = "Enter the client Object ID obtained from the Microsoft Entra admin center"
};
if (verifySelf)
{
    if (!Guid.TryParse(Environment.GetEnvironmentVariable("DAEMON_TENANT_ID"), out var tenantId) || tenantId == Guid.Empty)
    {
        Console.Error.WriteLine("Missing or invalid daemon configuration.");
        return 1;
    }

    config = new {
        Authority = $"https://login.microsoftonline.com/{tenantId}",
        ClientId = Environment.GetEnvironmentVariable("DAEMON_CLIENT_ID") ?? "",
        ClientSecret = Environment.GetEnvironmentVariable("DAEMON_CLIENT_SECRET") ?? "",
        ClientObjectId = Environment.GetEnvironmentVariable("DAEMON_OBJECT_ID") ?? ""
    };
}
if (!Guid.TryParse(config.ClientId, out var clientId) || clientId == Guid.Empty ||
    !Guid.TryParse(config.ClientObjectId, out var objectId) || objectId == Guid.Empty ||
    string.IsNullOrWhiteSpace(config.ClientSecret))
{
    Console.Error.WriteLine(verifySelf ? "Missing or invalid daemon configuration." : "Configure Program.cs as described in README.md.");
    return 1;
}

try
{
    // Keep this instance for the lifetime of the app to reuse its token cache.
    var msalClient = ConfidentialClientApplicationBuilder.Create(clientId.ToString())
        .WithClientSecret(config.ClientSecret)
        .WithAuthority(config.Authority)
        .Build();
    msalClient.AddInMemoryTokenCache();

    using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(1));
    var token = await msalClient.AcquireTokenForClient(["https://graph.microsoft.com/.default"])
        .ExecuteAsync(timeout.Token);
    using var httpClient = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false });
    var graphUri = $"https://graph.microsoft.com/v1.0/applications/{objectId}";
    using var request = new HttpRequestMessage(HttpMethod.Get, verifySelf ? graphUri + "?$select=id,appId" : graphUri);
    request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token.AccessToken);
    using var response = await httpClient.SendAsync(request, timeout.Token);
    if (response.StatusCode != HttpStatusCode.OK)
    {
        Console.Error.WriteLine($"Graph request failed (HTTP {(int)response.StatusCode}).");
        return 1;
    }

    using var document = JsonDocument.Parse(await response.Content.ReadAsStreamAsync(timeout.Token));
    if (!verifySelf)
    {
        Console.WriteLine(JsonSerializer.Serialize(document, new JsonSerializerOptions {
            WriteIndented = true, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
        }));
        return 0;
    }

    if (document.RootElement.ValueKind != JsonValueKind.Object ||
        !MatchesId(document.RootElement, "id", objectId) || !MatchesId(document.RootElement, "appId", clientId))
    {
        Console.Error.WriteLine("Graph returned an unexpected application.");
        return 1;
    }

    Console.WriteLine("PASS: verified own application in Microsoft Graph.");
    return 0;
}
catch (Exception ex) when (verifySelf && ex is MsalException or HttpRequestException or JsonException or OperationCanceledException or IOException)
{
    // SDK exceptions may contain tenant, request, or response details.
    Console.Error.WriteLine("Token acquisition, Graph request, or response validation failed.");
    return 1;
}

static bool MatchesId(JsonElement application, string property, Guid expected) =>
    application.TryGetProperty(property, out var value) && value.ValueKind == JsonValueKind.String &&
    value.TryGetGuid(out var actual) && actual == expected;
