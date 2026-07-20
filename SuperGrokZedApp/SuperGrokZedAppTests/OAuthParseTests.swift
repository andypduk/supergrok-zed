import XCTest
@testable import SuperGrokZedApp

final class OAuthParseTests: XCTestCase {
    func testParseCallbackHTTPRequest() {
        let request = """
        GET /callback?state=pxLcXcsTihTGGspsb7i0em2wTGTOWGqfexd4PRMj1d4&code=D5aKLtxhVx4RxM3kLv27mzayQjms0b0-ZLX-_AdRQ-EMGG1ISSs3Nu59lhXememt39I6W99Fpfyw4CW352ke6Q HTTP/1.1\r
        Host: 127.0.0.1:56121\r
        Connection: keep-alive\r
        \r

        """
        let parsed = XAIOAuthClient.parseCallbackRequest(request)
        XCTAssertEqual(parsed?.state, "pxLcXcsTihTGGspsb7i0em2wTGTOWGqfexd4PRMj1d4")
        XCTAssertEqual(
            parsed?.code,
            "D5aKLtxhVx4RxM3kLv27mzayQjms0b0-ZLX-_AdRQ-EMGG1ISSs3Nu59lhXememt39I6W99Fpfyw4CW352ke6Q"
        )
    }

    func testParseIgnoresNonCallback() {
        let request = "GET /favicon.ico HTTP/1.1\r\nHost: 127.0.0.1:56121\r\n\r\n"
        XCTAssertNil(XAIOAuthClient.parseCallbackRequest(request))
    }
}
