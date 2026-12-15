using System.Security.Claims;
using Api;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Xunit;

public class GreetingTests
{
    private const string Scope = "http://schemas.microsoft.com/identity/claims/scope";

    [Theory]
    [InlineData(Scope, "Other.Read Greeting.Read Other.Write", 200)]
    [InlineData(Scope, "Greeting.Read.All", 403)]
    [InlineData(ClaimTypes.Role, "Greeting.Read", 403)]
    [InlineData(null, null, 403)]
    public void AuthorizesOnlyTheExactDelegatedScope(string? type, string? value, int expected)
    {
        var claims = type is null ? Array.Empty<Claim>() : new[] { new Claim(type, value!) };
        var caller = new ClaimsPrincipal(new ClaimsIdentity(claims, "test"));
        var result = Assert.IsAssignableFrom<ObjectResult>(
            Greeting.Run(new DefaultHttpContext().Request, caller));

        Assert.Equal(expected, result.StatusCode);
        var body = Assert.IsType<string>(result.Value);
        if (expected == 200)
            Assert.StartsWith("Hello, world.", body);
        else
            Assert.Equal("Forbidden", body);
    }
}
