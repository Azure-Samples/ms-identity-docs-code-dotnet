FROM mcr.microsoft.com/dotnet/sdk:8.0 AS build
WORKDIR /src
COPY . .
RUN dotnet publish console-daemon/Cli.csproj --configuration Release --framework net8.0 --no-self-contained --output /out

FROM mcr.microsoft.com/dotnet/runtime:8.0
WORKDIR /app
COPY --from=build /out/ .
USER app
ENTRYPOINT ["dotnet", "Cli.dll", "--verify-self"]
