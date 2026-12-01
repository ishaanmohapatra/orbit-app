import Foundation
import WebKit

/// Walks your Schoology account in a hidden browser that shares the sign-in from
/// `SchoologySignInView`: home (upcoming + overdue), the activity feed, notifications,
/// messages, grades, every course's updates and materials. Each page is read with one
/// script and handed to `SchoologyClassifier`.
@MainActor
final class SchoologyCrawler: NSObject, WKNavigationDelegate {
    static let shared = SchoologyCrawler()
    static let base = "https://pway.schoology.com"

    enum CrawlError: LocalizedError {
        case notSignedIn, timeout
        var errorDescription: String? {
            switch self {
            case .notSignedIn: return "Signed out of Schoology. Sign in again in Connections."
            case .timeout: return "Schoology took too long to answer."
            }
        }
    }

    private var webView: WKWebView?
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var loadToken = 0
    private(set) var lastPages: [CrawlPage] = []
    var progress: ((String) -> Void)?

    private func makeWebView() -> WKWebView {
        if let w = webView { return w }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // same cookies as the sign-in screen
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 2000), configuration: config)
        w.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        w.navigationDelegate = self
        webView = w
        return w
    }

    /// Full crawl. `maxCourses` keeps a run inside iOS background time limits.
    func crawl(maxCourses: Int = 14, includeMaterials: Bool = true) async throws -> [CrawlPage] {
        let w = makeWebView()
        var pages: [CrawlPage] = []

        let home = try await visit("/home", in: w, settle: 3.0)
        guard home.loggedIn else { throw CrawlError.notSignedIn }
        pages.append(home)

        for path in ["/home/upcoming", "/home/recent_activity", "/home/notifications", "/messages", "/grades/grades", "/courses"] + RemoteConfig.current.extraPages {
            progress?("Reading \(path)…")
            if let p = try? await visit(path, in: w, settle: 2.0), p.loggedIn { pages.append(p) }
        }

        // Every course you're enrolled in.
        var courseIDs: [String] = []
        for p in pages {
            for l in p.links {
                if let u = URL(string: l.href), let id = SchoologyClassifier.courseID(in: u.path), !courseIDs.contains(id) { courseIDs.append(id) }
            }
        }
        for (i, id) in courseIDs.prefix(maxCourses).enumerated() {
            progress?("Course \(i + 1) of \(min(courseIDs.count, maxCourses))…")
            if let p = try? await visit("/course/\(id)/updates", in: w, settle: 1.6), p.loggedIn { pages.append(p) }
            if includeMaterials, let p = try? await visit("/course/\(id)/materials", in: w, settle: 1.6), p.loggedIn { pages.append(p) }
        }
        progress?("Done")
        lastPages = pages
        return pages
    }

    private func visit(_ path: String, in w: WKWebView, settle: TimeInterval) async throws -> CrawlPage {
        guard let url = URL(string: Self.base + path) else { throw URLError(.badURL) }
        try await load(url, in: w)
        try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))   // let AJAX panels fill in
        // Scroll once so lazy feeds load a second batch.
        _ = try? await w.evaluateJavaScript("window.scrollTo(0, document.body.scrollHeight); true")
        try? await Task.sleep(nanoseconds: 700_000_000)
        let remote = RemoteConfig.current.extractorJS
        guard let json = try await w.evaluateJavaScript(remote.isEmpty ? Self.extractor : remote) as? String,
              let data = json.data(using: .utf8) else { throw URLError(.cannotParseResponse) }
        return try JSONDecoder().decode(CrawlPage.self, from: data)
    }

    private func load(_ url: URL, in w: WKWebView) async throws {
        loadToken += 1
        let token = loadToken
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            loadContinuation?.resume(throwing: CancellationError())
            loadContinuation = c
            w.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, self.loadToken == token, let pending = self.loadContinuation else { return }
                self.loadContinuation = nil
                pending.resume(throwing: CrawlError.timeout)
            }
        }
    }

    private func finish(_ error: Error?) {
        guard let c = loadContinuation else { return }
        loadContinuation = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.finish(nil) }
    }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(error) }
    }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(error) }
    }

    /// Reads the Genesis gradebook "Assignments" table using the saved Genesis sign-in.
    func genesisRows() async throws -> [[String]] {
        let w = makeWebView()
        try await load(GenesisBrowser.assignments, in: w)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let onLogin = (try? await w.evaluateJavaScript("!!document.querySelector('input[type=password]')")) as? Bool ?? true
        if onLogin || (w.url?.absoluteString.lowercased().contains("listassignments") != true) { throw CrawlError.notSignedIn }
        guard let s = try await w.evaluateJavaScript(GenesisBrowser.rowsScript) as? String,
              let data = s.data(using: .utf8) else { throw URLError(.cannotParseResponse) }
        return try JSONDecoder().decode([[String]].self, from: data)
    }

    /// JSON report of the last crawl, for tuning the reader to your district's pages.
    func debugReport() -> String {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(lastPages)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    // MARK: - Page reader (runs inside Schoology)

    static let extractor = #"""
    (function () {
      var clip = function (s, n) { return (s || '').replace(/[ \t ]+/g, ' ').replace(/\n\s*\n+/g, '\n').trim().slice(0, n); };
      var abs = function (h) { try { return new URL(h, location.href).href; } catch (e) { return ''; } };
      var DATE = /(mon|tue|wed|thu|fri|sat|sun)[a-z]*,?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)|\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}|\b\d{1,2}\/\d{1,2}\/\d{2,4}\b|\btoday\b|\btomorrow\b/i;
      var WANT = /\/(assignment|assessment|assessment_delivery|discussion|event|page|link|file|album)\/|\/messages\/view\/|\/course\/\d+/;
      var SKIP = /\/(user|logout|login|apps|help|support)\b/;

      function ctxOf(a) {
        var el = a, prev = a;
        for (var i = 0; i < 8 && el.parentElement; i++) {
          prev = el; el = el.parentElement;
          var t = el.innerText || '';
          if (t.length > 900) return prev.parentElement === el ? (prev === a ? el : prev) : prev;
          if (/^(LI|TR|ARTICLE)$/.test(el.tagName)) return el;
          if (/(event|item|row|submission|entry|card|assignment|upcoming-)/i.test(el.className || '') && t.length > (a.innerText || '').length + 4) return el;
        }
        return el;
      }
      function headingOf(el) {
        var cur = el;
        for (var d = 0; d < 6 && cur; d++) {
          var sib = cur.previousElementSibling, steps = 0;
          while (sib && steps < 40) {
            var t = (sib.innerText || '').trim();
            if (t && t.length < 80 && DATE.test(t)) return t;
            sib = sib.previousElementSibling; steps++;
          }
          cur = cur.parentElement;
        }
        return '';
      }
      function courseOf(a) {
        var g = a.closest('[class*="gradebook-course"],[class*="course-item"],[class*="realm"],[id*="course"]');
        if (g) {
          var t = g.querySelector('[class*="course-title"],[class*="gradebook-course-title"],a[href*="/course/"]');
          if (t && t !== a && (t.innerText || '').trim()) return clip(t.innerText, 120);
        }
        var el = a;
        for (var i = 0; i < 10 && el.parentElement; i++) {
          el = el.parentElement;
          var links = el.querySelectorAll('a[href*="/course/"]');
          for (var j = 0; j < links.length; j++) {
            var c = links[j], h = c.getAttribute('href') || '';
            if (c !== a && /\/course\/\d+(\/(updates|materials))?\/?$/.test(h) && (c.innerText || '').trim()) return clip(c.innerText, 120);
          }
        }
        return '';
      }

      var PERIOD = /(marking period|quarter|semester|trimester|term|\bmp|\bq)\s*-?\s*\d\b/i;
      function periodOf(el) {
        var cur = el;
        for (var d = 0; d < 14 && cur; d++) {
          var cls = (cur.className && cur.className.toString) ? cur.className.toString() : '';
          if (/period|grading/i.test(cls)) {
            var t0 = cur.querySelector('[class*="title"],th,td,h2,h3,h4');
            var tt = t0 ? (t0.innerText || '').trim() : '';
            if (tt && tt.length < 80 && PERIOD.test(tt)) return tt;
          }
          var sib = cur.previousElementSibling, steps = 0;
          while (sib && steps < 80) {
            var t = (sib.innerText || '').trim();
            if (t && t.length < 80 && PERIOD.test(t)) return t;
            sib = sib.previousElementSibling; steps++;
          }
          cur = cur.parentElement;
        }
        return '';
      }

      var links = [], seen = {};
      document.querySelectorAll('a[href]').forEach(function (a) {
        var href = abs(a.getAttribute('href'));
        if (!href || href.indexOf('schoology.com') < 0 || !WANT.test(href) || SKIP.test(href)) return;
        var c = ctxOf(a);
        var key = href + '|' + (a.innerText || '').trim();
        if (seen[key]) return; seen[key] = 1;
        var crs = courseOf(a);
        links.push({
          href: href,
          text: clip(a.innerText || a.getAttribute('title') || '', 200),
          ctx: clip(c.innerText, 800),
          heading: headingOf(c),
          overdue: !!a.closest('[class*="overdue"],[id*="overdue"],[class*="late"]'),
          course: crs,
          group: !crs && !!(c.querySelector && c.querySelector('a[href*="/group/"]')),
          period: location.pathname.indexOf('/grades') === 0 ? periodOf(c) : ''
        });
      });

      var posts = [], taken = [];
      var cands = document.querySelectorAll('li[id^="edge-assoc"],li[class*="edge"],[class*="s-edge-type"],[class*="update-post"],[class*="message-row"],[class*="notification"] li,article');
      cands.forEach(function (el) {
        for (var i = 0; i < taken.length; i++) { if (taken[i].contains(el) || el.contains(taken[i])) return; }
        var text = (el.innerText || '').trim();
        var who = el.querySelector('a[href*="/user/"]');
        if (text.length < 25 || text.length > 8000 || !who) return;
        taken.push(el);
        var body = el.querySelector('[class*="update-body"],[class*="body"],[class*="message-text"],p');
        var time = null, tsel = ['time', '[class*="created"]', '[class*="timestamp"]', '.small.gray', 'span.gray', '[class*="-time"]'];
        for (var k = 0; k < tsel.length && !time; k++) { time = el.querySelector(tsel[k]); }
        var crs = el.querySelector('a[href*="/course/"],a[href*="/group/"]');
        var link = el.querySelector('a[href*="/update/"],a[href*="/messages/view/"],a[href*="/discussion/"]');
        posts.push({
          id: el.id || '',
          author: clip(who.innerText, 80),
          course: crs ? clip(crs.innerText, 120) : '',
          body: clip(body ? body.innerText : text, 4000),
          time: time ? clip(time.innerText, 80) : '',
          href: link ? abs(link.getAttribute('href')) : '',
          group: !!el.querySelector('a[href*="/group/"]') && !el.querySelector('a[href*="/course/"]')
        });
      });

      var h = document.querySelector('#center-top h2, .page-title, h2.page-title, #main-inner h2, h1');
      return JSON.stringify({
        url: location.href,
        title: document.title || '',
        heading: h ? clip(h.innerText, 160) : '',
        loggedIn: location.pathname.indexOf('/login') !== 0 && !document.querySelector('input[type=password]'),
        links: links.slice(0, 1500),
        posts: posts.slice(0, 200)
      });
    })();
    """#
}
