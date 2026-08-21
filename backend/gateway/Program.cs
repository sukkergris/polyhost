using Serilog;

var builder = WebApplication.CreateBuilder(args);

builder.Host.UseSerilog(
    (context, services, configuration) =>
        configuration
            .ReadFrom.Configuration(context.Configuration)
            .ReadFrom.Services(services)
            .Enrich.FromLogContext()
);

builder.Services.AddReverseProxy()
    .LoadFromConfig(builder.Configuration.GetSection("ReverseProxy"));

var app = builder.Build();

app.UseSerilogRequestLogging();

app.MapGet("/", () => "Hello World!");


app.MapGet("/config", () => app.Configuration["APPSETTING"]);

app.MapGet(
    "/env",
    () =>
        string.Join(
            "\n",
            Environment
                .GetEnvironmentVariables()
                .Cast<System.Collections.DictionaryEntry>()
                .OrderBy(e => (string)e.Key)
                .Select(e => $"{e.Key}={e.Value}")
        )
);

app.MapReverseProxy();

app.Run();
