using System;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Security.Cryptography.X509Certificates;
using Mono.Options;
using RocketForce;

namespace Kennedy.Server;

internal static class ServerCommandLine
{
    private const string LocalCertFile = "localhost-kennedy.crt";
    private const string LocalKeyFile = "localhost-kennedy.key";
    private const string LocalSubjectName = "CN=localhost, O=Stargate Proxy Local Certificate, OU=gemi.dev";

    public static bool TryLoad(string[] args, [NotNullWhen(true)] out Settings? settings,
        [NotNullWhen(true)] out X509Certificate2? certificate, out int exitCode)
    {
        settings = null;
        certificate = null;
        exitCode = 1;

        string host = "localhost";
        int port = 1965;
        string? certPath = null;
        string? keyPath = null;
        string? publicRoot = null;
        string? dataRoot = null;
        bool help = false;

        var options = new OptionSet
        {
            { "host=", "Capsule hostname (default: localhost).", value => host = value },
            { "port=", "TCP port (default: 1965).", (int value) => port = value },
            { "cert=", "Path to the TLS certificate in PEM format. Requires --key.", value => certPath = value },
            { "key=", "Path to the TLS private key in PEM format. Requires --cert.", value => keyPath = value },
            { "public-root=", "Directory containing the capsule's public files (required).", value => publicRoot = value },
            { "crawl-data-root=", "Directory containing the search index and archive (required).", value => dataRoot = value },
            { "help", "Show this help and exit.", _ => help = true }
        };

        try
        {
            var extra = options.Parse(args);
            if (extra.Count != 0)
                throw new OptionException($"Unexpected argument '{extra[0]}'.", extra[0]);

            if (help)
            {
                Console.WriteLine("Usage: Kennedy.Server --public-root <directory> --crawl-data-root <directory> [options]");
                options.WriteOptionDescriptions(Console.Out);
                Console.WriteLine($"With both TLS options omitted, Kennedy generates a fresh {LocalCertFile} and {LocalKeyFile} in the working directory, overwriting any existing pair.");
                exitCode = 0;
                return false;
            }

            if (Uri.CheckHostName(host) != UriHostNameType.Dns)
                throw new OptionException("Provide a valid DNS hostname for --host.", "host");
            if (port < 1 || port > 65535)
                throw new OptionException("--port must be between 1 and 65535.", "port");
            if ((certPath is null) != (keyPath is null))
                throw new OptionException("--cert and --key must be supplied together.", "cert");

            publicRoot = RequireDirectory(publicRoot, "public-root");
            dataRoot = RequireDirectory(dataRoot, "crawl-data-root");
            RequireFile(Path.Combine(publicRoot, "index.gmi"), "public-root");
            RequireFile(Path.Combine(dataRoot, "doc-index.db"), "crawl-data-root");
            RequireFile(Path.Combine(dataRoot, "archive.db"), "crawl-data-root");
            RequireDirectory(Path.Combine(dataRoot, "Packs"), "crawl-data-root");

            if (certPath is null)
            {
                certPath = Path.GetFullPath(LocalCertFile);
                keyPath = Path.GetFullPath(LocalKeyFile);
                Console.WriteLine("No certificate and private key specified. Generating a new pair.");
                Console.WriteLine($"Certificate file path: \"{certPath}\"");
                Console.WriteLine($"Private key file path: \"{keyPath}\"");
                if (!CertificateUtils.CreateLocalCertificates(certPath, keyPath, LocalSubjectName))
                    throw new IOException("Could not create the localhost certificate and private key.");
            }

            certPath = RequireFile(certPath, "cert");
            keyPath = RequireFile(keyPath, "key");
            if (!CertificateUtils.TryLoadCertificate(certPath, keyPath, out certificate) || certificate is null)
                throw new OptionException($"Could not load the TLS pair '{certPath}' and '{keyPath}'. Check the PEM format and that the key matches.", "cert");

            settings = new Settings
            {
                Host = host,
                Port = port,
                PublicRoot = publicRoot,
                DataRoot = dataRoot
            };
            return true;
        }
        catch (Exception ex) when (ex is OptionException or ArgumentException or IOException or UnauthorizedAccessException)
        {
            Console.Error.WriteLine($"Error: {ex.Message}");
            Console.Error.WriteLine("Try Kennedy.Server --help for usage.");
            return false;
        }
    }

    private static string RequireDirectory(string? value, string option)
    {
        if (string.IsNullOrWhiteSpace(value))
            throw new OptionException($"--{option} requires a directory.", option);

        string path = Path.GetFullPath(value);
        if (!Directory.Exists(path))
            throw new OptionException($"--{option}: directory '{path}' does not exist.", option);

        // The static file handler and database readers expect a trailing separator.
        return Path.EndsInDirectorySeparator(path) ? path : path + Path.DirectorySeparatorChar;
    }

    private static string RequireFile(string? value, string option)
    {
        if (string.IsNullOrWhiteSpace(value))
            throw new OptionException($"--{option} requires a file.", option);

        string path = Path.GetFullPath(value);
        if (!File.Exists(path))
            throw new OptionException($"--{option}: file '{path}' does not exist.", option);

        return path;
    }

}
