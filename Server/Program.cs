using Kennedy.Server.Controllers;
using RocketForce;

namespace Kennedy.Server;

class Program
{
    static int Main(string[] args)
    {
        if (!ServerCommandLine.TryLoad(args, out var settings, out var certificate, out var exitCode))
        {
            return exitCode;
        }

        Settings.Global = settings;
        using var serverCertificate = certificate;
        GeminiServer server = new GeminiServer(settings.Host, settings.Port, serverCertificate, settings.PublicRoot)
        {
            IsMaskingRemoteIPs = false
        };

        //text search
        server.OnRequest(RoutePaths.SearchRoute, SearchController.Search);
        server.OnRequest(RoutePaths.SearchStatsRoute, SearchController.Stats);
        server.OnRequest("/lucky", SearchController.LuckySearch);

        //site-search routes
        server.OnRequest(RoutePaths.SiteSearchCreateRoute, SearchController.SiteSearchCreate);
        server.OnRequest(RoutePaths.SiteSearchRunRoute, SearchController.SiteSearchRun);

        //image search
        server.OnRequest(RoutePaths.ImageSearchRoute, ImageSearchController.Search);

        //archive routes
        server.OnRequest(RoutePaths.ViewUrlFullHistoryRoute, ArchiveController.UrlFullHistory);
        server.OnRequest(RoutePaths.ViewUrlUniqueHistoryRoute, ArchiveController.UrlHistory);
        server.OnRequest(RoutePaths.ViewCachedRoute, ArchiveController.Cached);
        server.OnRequest(RoutePaths.ViewDiffHistoryRoute, ArchiveController.DiffHistory);
        server.OnRequest(RoutePaths.ViewDiffRoute, ArchiveController.Diff);
        server.OnRequest(RoutePaths.SearchArchiveRoute, ArchiveController.Search);
        server.OnRequest(RoutePaths.ArchiveStatsRoute, ArchiveController.Stats);

        //tool routes
        server.OnRequest(RoutePaths.CertCheckRoute, CertsController.Check);
        server.OnRequest(RoutePaths.DomainBacklinksRoute, ReportsController.DomainBacklinks);
        server.OnRequest(RoutePaths.RobotsTesterRoute, ToolsController.RobotsTester);
        server.OnRequest(RoutePaths.SiteHealthRoute, ReportsController.SiteHealth);
        server.OnRequest(RoutePaths.UrlInfoRoute, SearchController.UrlInfo);
        server.OnRequest(RoutePaths.UrlTesterRoute, ToolsController.UrlTester);

        server.OnRequest("/observatory/known-hosts", SearchController.KnownHosts);
        server.OnRequest("/observatory/security.txt", SearchController.SecurityTxt);
        server.OnRequest("/observatory/favicon.txt", SearchController.Favicon);

        //deprecate old hashtags/mentions
        server.AddRedirect(new Redirect
        {
            IsTemporary = false,
            UrlPrefix = "/delorean",
            TargetUrl = "/archive/"
        });

        //handle old "view cached" links
        server.AddRedirect(new Redirect
        {
            IsTemporary = false,
            UrlPrefix = "/cached",
            TargetUrl = "/archive/"
        });

        server.AddRedirect(new Redirect
        {
            IsTemporary = false,
            UrlPrefix = "/mentions/",
            TargetUrl = "/mentions-and-hashtags.gmi"
        });
        server.AddRedirect(new Redirect
        {
            IsTemporary = false,
            UrlPrefix = "/hashtags/",
            TargetUrl = "/mentions-and-hashtags.gmi"
        });

        server.Run();
        return 0;
    }
}
