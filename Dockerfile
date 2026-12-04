# syntax=docker/dockerfile:1

# ---- Build stage: .NET 6 SDK (WebApi.csproj targets net6.0, Microsoft.NET.Sdk.Web) ----
FROM mcr.microsoft.com/dotnet/sdk:6.0 AS build
WORKDIR /src

# The runtime image (mcr.microsoft.com/dotnet/runtime:6.0) does not contain the
# Microsoft.AspNetCore.App shared framework that this web application needs,
# so the application is published self-contained for the target runtime.
ARG RUNTIME_ID=linux-x64

# Copy the project file first so the restore layer is cached
COPY WebApi.csproj ./
RUN dotnet restore WebApi.csproj -r ${RUNTIME_ID}

# Copy the source and publish (publish restores and builds the project itself)
COPY . .
RUN dotnet publish WebApi.csproj -c Release -o /app/publish -r ${RUNTIME_ID} --self-contained true

# ---- Runtime stage: the job's base image ----
FROM mcr.microsoft.com/dotnet/runtime:6.0 AS final
WORKDIR /app

COPY --from=build /app/publish .

# Non-root user
RUN groupadd --system --gid 1001 appgroup \
    && useradd --system --uid 1001 --gid appgroup --no-create-home --shell /usr/sbin/nologin appuser \
    && chown -R appuser:appgroup /app
USER appuser

ENV ASPNETCORE_URLS=http://+:8080 \
    DOTNET_RUNNING_IN_CONTAINER=true \
    DOTNET_EnableDiagnostics=0

EXPOSE 8080

ENTRYPOINT ["./WebApi"]
