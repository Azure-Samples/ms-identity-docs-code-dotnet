using System.Net;
using System.Net.Http.Json;
using System.Reflection;
using System.Security.Claims;
using System.Text.Encodings.Web;
using System.Text.Json;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using Xunit;

public class ForecastTests
{
    [Theory]
    [InlineData(null, HttpStatusCode.Unauthorized)]
    [InlineData("Forecast.Write", HttpStatusCode.Forbidden)]
    [InlineData("Forecast.Read", HttpStatusCode.OK)]
    public async Task EndpointEnforcesItsRolePolicy(string? role, HttpStatusCode expected)
    {
        // The docs snippet uses top-level statements. Locate its internal Program without
        // modifying the published sample to expose a public test-only marker.
        var entryPoint = Assembly.Load("Api").EntryPoint!.DeclaringType!;
        using var factory = (IFactory)Activator.CreateInstance(typeof(Factory<>).MakeGenericType(entryPoint))!;
        using var client = factory.CreateClient();
        if (role != null)
            client.DefaultRequestHeaders.Add("X-Test-Role", role);
        using var response = await client.GetAsync("https://localhost/weatherforecast");
        Assert.Equal(expected, response.StatusCode);
        if (expected == HttpStatusCode.OK)
        {
            var forecasts = await response.Content.ReadFromJsonAsync<JsonElement[]>();
            Assert.Equal(5, forecasts!.Length);
            Assert.All(forecasts, f => Assert.True(f.TryGetProperty("temperatureC", out _)));
        }
    }

    private interface IFactory : IDisposable
    {
        HttpClient CreateClient();
    }

    private sealed class Factory<T> : WebApplicationFactory<T>, IFactory where T : class
    {
        protected override void ConfigureWebHost(IWebHostBuilder builder)
        {
            builder.ConfigureServices(services =>
            {
                services.AddAuthentication().AddScheme<AuthenticationSchemeOptions, MockCaller>("Test", _ => { });
                services.PostConfigure<AuthenticationOptions>(o => o.DefaultScheme = "Test");
            });
        }
    }

    private sealed class MockCaller(IOptionsMonitor<AuthenticationSchemeOptions> options,
        ILoggerFactory logger, UrlEncoder encoder) : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
    {
        protected override Task<AuthenticateResult> HandleAuthenticateAsync()
        {
            if (!Request.Headers.TryGetValue("X-Test-Role", out var role))
                return Task.FromResult(AuthenticateResult.NoResult());
            var identity = new ClaimsIdentity(new[] { new Claim(ClaimTypes.Role, role.ToString()) }, Scheme.Name);
            return Task.FromResult(AuthenticateResult.Success(
                new AuthenticationTicket(new ClaimsPrincipal(identity), Scheme.Name)));
        }
    }
}
