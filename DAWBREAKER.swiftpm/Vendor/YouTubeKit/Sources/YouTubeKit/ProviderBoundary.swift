// DAWBREAKER integration: keep provider-supplied code URLs on the HTTPS provider origin.
import Foundation

enum ProviderBoundary {
    static func provider(_ url: URL) -> Bool {
        guard let p = URLComponents(url: url, resolvingAgainstBaseURL: false),
              p.scheme?.lowercased() == "https", p.user == nil, p.password == nil,
              p.port == nil || p.port == 443, let host = p.host?.lowercased() else { return false }
        return ["youtube.com","www.youtube.com","m.youtube.com","music.youtube.com","www.youtube-nocookie.com",
                "youtubei.googleapis.com","www.googleapis.com"].contains(host)
    }

    static func script(_ value: String) -> URL? {
        guard value.utf8.count <= 4096, !value.contains("\\"),
              let base = URL(string: "https://www.youtube.com"),
              let url = URL(string: value, relativeTo: base)?.absoluteURL, provider(url),
              let p = URLComponents(url: url, resolvingAgainstBaseURL: false),
              p.query == nil, p.fragment == nil, p.percentEncodedPath.hasPrefix("/s/player/"),
              p.percentEncodedPath.hasSuffix("/base.js"),
              !p.percentEncodedPath.contains("%"),
              !p.percentEncodedPath.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        return url
    }
}

#if canImport(Darwin)
/// No provider response may redirect a request, particularly executable player JavaScript,
/// to an unrelated origin. Shared cookies and credentials are not needed for the local method.
final class ProviderRedirect: NSObject, URLSessionTaskDelegate {
    private let playerScript: Bool
    private var count = 0
    init(playerScript: Bool = false) { self.playerScript = playerScript }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        count += 1
        guard count <= 5, let url = request.url, ProviderBoundary.provider(url),
              !playerScript || ProviderBoundary.script(url.absoluteString) != nil else { completionHandler(nil); return }
        var clean = request
        clean.httpShouldHandleCookies = false
        completionHandler(clean)
    }

    static func data(_ request: URLRequest, playerScript: Bool = false) async throws -> Data {
        guard #available(iOS 15.0, watchOS 8.0, tvOS 15.0, macOS 12.0, *),
              let url = request.url, ProviderBoundary.provider(url),
              !playerScript || ProviderBoundary.script(url.absoluteString) != nil else { throw URLError(.unsupportedURL) }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request, delegate: ProviderRedirect(playerScript: playerScript))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let final = response.url, ProviderBoundary.provider(final),
              !playerScript || ProviderBoundary.script(final.absoluteString) != nil,
              data.count <= 32 * 1_048_576 else { throw URLError(.badServerResponse) }
        return data
    }
}
#endif
