# syntax=docker/dockerfile:1

# ---- Build stage: .NET 6 SDK publishes the ASP.NET Core Web API ----
FROM mcr.microsoft.com/dotnet/sdk:6.0 AS build
WORKDIR /src

# Copy the project file first so the restore layer is cached
COPY WebApi.csproj ./
RUN dotnet restore WebApi.csproj -r linux-x64

# Copy the source and publish. The runtime image (dotnet/runtime) has no
# ASP.NET Core shared framework, so the application is published self-contained.
COPY . .
RUN dotnet publish WebApi.csproj -c Release -r linux-x64 --self-contained true -o /app/publish

# ---- Runtime stage ----
FROM mcr.microsoft.com/dotnet/runtime:6.0 AS final
WORKDIR /app

ENV ASPNETCORE_URLS=http://+:8080 \
    DOTNET_RUNNING_IN_CONTAINER=true \
    DOTNET_EnableDiagnostics=0

COPY --from=build --chown=10001:10001 /app/publish ./

EXPOSE 8080

# Run as a non-root user
USER 10001:10001

ENTRYPOINT ["./WebApi"]
