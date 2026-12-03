FROM mcr.microsoft.com/dotnet/sdk:6.0 AS build
WORKDIR /src

# Copy the project file first to leverage Docker layer caching for restore
COPY *.csproj ./
RUN dotnet restore

# Copy the remaining source files and publish self-contained
# The runtime stage uses mcr.microsoft.com/dotnet/runtime:6.0 which does not
# include the ASP.NET Core shared framework, so we publish self-contained.
COPY . ./
RUN dotnet publish -c Release -o /app/publish -r linux-x64 --self-contained true

# Runtime stage
FROM mcr.microsoft.com/dotnet/runtime:6.0
WORKDIR /app
EXPOSE 8080

# Copy published output from the build stage
COPY --from=build /app/publish .

# Set the application to listen on port 8080
ENV ASPNETCORE_URLS=http://+:8080

# Create a non-root user and set ownership
RUN adduser --disabled-password --home /home/app --shell /bin/sh app
RUN chown -R app:app /app
USER app

ENTRYPOINT ["dotnet", "WebApi.dll"]
