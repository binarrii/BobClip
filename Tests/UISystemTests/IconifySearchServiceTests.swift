import XCTest
@testable import UISystem

final class IconifySearchServiceTests: XCTestCase {
    func testFiltersNonCommercialSPDXAndExcludedSets() async throws {
        let payload: [String: Any] = [
            "icons": [
                "mdi:home",
                "lucide:search",
                "streamline-ultimate-color:folder",
                "streamline-emojis-color:smile",
                "gcp:compute-engine",
                "icon-park:camera",
                "marketeq:chart",
                "meteocons:sun",
                "nc-set:blocked-nc",
                "nc-sa-set:blocked-nc-sa",
                "icon-park-outline:check"
            ],
            "collections": [
                "mdi": ["name": "Material Design Icons", "license": ["spdx": "Apache-2.0"]],
                "lucide": ["name": "Lucide", "license": ["spdx": "ISC"]],
                "streamline-ultimate-color": ["name": "Streamline Color", "license": ["spdx": "CC-BY-4.0"]],
                "streamline-emojis-color": ["name": "Streamline Emojis Color", "license": ["spdx": "CC-BY-4.0"]],
                "gcp": ["name": "Google Cloud", "license": ["spdx": "Apache-2.0"]],
                "icon-park": ["name": "IconPark", "license": ["spdx": "Apache-2.0"]],
                "marketeq": ["name": "Marketeq", "license": ["spdx": "MIT"]],
                "meteocons": ["name": "Meteocons", "license": ["spdx": "MIT"]],
                "nc-set": ["name": "NC Set", "license": ["spdx": "CC-BY-NC-4.0"]],
                "nc-sa-set": ["name": "NC SA Set", "license": ["spdx": "CC-BY-NC-SA-4.0"]],
                "icon-park-outline": ["name": "IconPark Outline", "license": ["spdx": "Apache-2.0"]]
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let service = IconifySearchService(transport: { request in
            XCTAssertTrue(request.url?.absoluteString.contains("api.iconify.design/search") == true)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (jsonData, response)
        })

        let results = try await service.search(query: "home", limit: 50)
        let ids = results.map(\.id)

        XCTAssertEqual(ids, ["mdi:home", "lucide:search", "icon-park-outline:check"])
    }

    func testNonCommercialLicenseDetection() {
        XCTAssertTrue(IconifySearchService.isNonCommercialLicense(spdx: "CC-BY-NC"))
        XCTAssertTrue(IconifySearchService.isNonCommercialLicense(spdx: "CC-BY-NC-ND-4.0"))
        XCTAssertTrue(IconifySearchService.isNonCommercialLicense(spdx: "CC-BY-NC-SA-4.0"))
        XCTAssertTrue(IconifySearchService.isNonCommercialLicense(spdx: nil, title: "Non-Commercial License"))
        XCTAssertFalse(IconifySearchService.isNonCommercialLicense(spdx: "MIT"))
        XCTAssertFalse(IconifySearchService.isNonCommercialLicense(spdx: "Apache-2.0"))
        XCTAssertFalse(IconifySearchService.isNonCommercialLicense(spdx: "CC-BY-4.0"))
    }
}
