import Foundation
import VCamEntity

public extension WebRenderer.Resource {
    /// The object only ever has one of the two set
    init(web: SceneObject.Web) {
        if let url = web.url {
            self = .url(url)
        } else {
            self = .path(bookmark: web.path ?? .init())
        }
    }
}

public extension WebRenderer {
    static func showPreferencesForAdding(url: String = "https://x.com/vcamapp") {
        showPreferences(url: url, bookmarkData: nil, width: nil, height: nil, fps: nil, css: nil, js: nil)
    }

    static func showPreferencesForAdding(path: String) {
        let bookmarkData = URL(string: path).flatMap {
            try? $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        showPreferences(url: nil, bookmarkData: bookmarkData, width: nil, height: nil, fps: nil, css: nil, js: nil)
    }

    private static func showPreferences(url: String?, bookmarkData: Data?, width: Int?, height: Int?, fps: Int?, css: String?, js: String?) {
        showPreferences(url: url, bookmarkData: bookmarkData, width: width, height: height, fps: fps, css: css, js: js) { renderer in
            SceneObjectManager.shared.addWeb(renderer)
        }
    }
}
