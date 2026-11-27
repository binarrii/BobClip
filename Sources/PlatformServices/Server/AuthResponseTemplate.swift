import Foundation

/// Renders the dark-mode-aware HTML response page returned by `/callback/<ext_id>/<method>`.
public enum AuthResponseTemplate: Sendable {
    public static let defaultHTMLTemplate = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>%TITLE%</title>
      <style>
        :root {
          color-scheme: light dark;
          --bg: #f5f5f7;
          --card: #ffffff;
          --text: #1d1d1f;
          --muted: #6e6e73;
          --accent: #0a84ff;
          --border: rgba(0, 0, 0, 0.08);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #1c1c1e;
            --card: #2c2c2e;
            --text: #f5f5f7;
            --muted: #aeaeb2;
            --border: rgba(255, 255, 255, 0.12);
          }
        }
        body {
          margin: 0;
          min-height: 100vh;
          display: grid;
          place-items: center;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
          background: var(--bg);
          color: var(--text);
        }
        main {
          max-width: 440px;
          padding: 28px 32px;
          border-radius: 14px;
          background: var(--card);
          border: 1px solid var(--border);
          box-shadow: 0 10px 30px rgba(0, 0, 0, 0.08);
          text-align: center;
        }
        h1 {
          margin: 0 0 10px;
          font-size: 20px;
          font-weight: 600;
        }
        p {
          margin: 0 0 8px;
          font-size: 14px;
          line-height: 1.5;
          color: var(--muted);
        }
        .instruction {
          margin-top: 12px;
          color: var(--text);
          font-weight: 500;
        }
        .info {
          margin-top: 10px;
          font-size: 12px;
          opacity: 0.75;
        }
      </style>
    </head>
    <body>
      <main>
        <h1 id="status-title">%TITLE%</h1>
        <p id="status-message">%MESSAGE%</p>
        <p id="status-instruction" class="instruction">%INSTRUCTION%</p>
        <p id="status-info" class="info">%INFO%</p>
      </main>
    </body>
    </html>
    """

    public static func render(
        title: String,
        message: String,
        instruction: String,
        info: String,
        bundle: Bundle = .main
    ) -> String {
        let template = loadTemplate(bundle: bundle)
        return template
            .replacingOccurrences(of: "%TITLE%", with: escapeHTML(title))
            .replacingOccurrences(of: "%MESSAGE%", with: escapeHTML(message))
            .replacingOccurrences(of: "%INSTRUCTION%", with: escapeHTML(instruction))
            .replacingOccurrences(of: "%INFO%", with: escapeHTML(info))
    }

    private static func loadTemplate(bundle: Bundle) -> String {
        if let url = bundle.url(forResource: "AuthResponse", withExtension: "html"),
           let contents = try? String(contentsOf: url, encoding: .utf8),
           contents.contains("%TITLE%") {
            return contents
        }
        return defaultHTMLTemplate
    }

    public static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
