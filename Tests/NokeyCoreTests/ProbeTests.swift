import Foundation
import XCTest

@testable import NokeyCore

final class ProbeTests: XCTestCase {
    func parse(_ provider: String, _ text: String) throws -> Receipt {
        try ProbeClient.parse(Data(text.utf8), provider: XCTUnwrap(Provider.named(provider)))
    }
    func testMoneyIsTypedAndCurrenciesStaySeparate() throws {
        let ds = try parse(
            "deepseek",
            #"{"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"3.08"},{"currency":"USD","total_balance":"0.00"}]}"#
        )
        XCTAssertEqual(ds.scope, "account_balance")
        XCTAssertEqual(ds.values.map(\.value), ["3.08", "0.00"])
        XCTAssertEqual(ds.values.map(\.unit), ["CNY", "USD"])
        XCTAssertEqual(ds.available, false)
        let or = try parse(
            "openrouter",
            #"{"data":{"limit":100,"limit_remaining":74.5,"label":"PRIVATE-KEY-HINT","creator_user_id":"PRIVATE-OWNER"}}"#
        )
        XCTAssertEqual(or.values, [Measurement(unit: "USD", value: "74.5", limit: "100")])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(or), as: UTF8.self).contains("PRIVATE"))
        let unbounded = try parse("openrouter", #"{"data":{"limit":null,"limit_remaining":null}}"#)
        XCTAssertEqual(unbounded.scope, "no_key_limit")
        XCTAssertTrue(unbounded.values.isEmpty)
        let small = try parse("openrouter", #"{"data":{"limit":1,"limit_remaining":1e-6}}"#)
        XCTAssertEqual(small.values.first?.value, "0.000001")
    }
    func testNoRedirects() throws {
        let target = try XCTUnwrap(URL(string: "https://example.org/moved"))
        let url = try XCTUnwrap(URL(string: "https://api.deepseek.com/user/balance"))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: url)
        let response = try XCTUnwrap(
            HTTPURLResponse(
                url: url, statusCode: 307, httpVersion: nil, headerFields: ["Location": target.absoluteString]))
        let done = expectation(description: "A redirect is rejected")
        NoRedirects().urlSession(
            session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: target)
        ) { next in
            XCTAssertNil(next)
            done.fulfill()
        }
        wait(for: [done], timeout: 0.5)
    }
    func testCreditsAndConnection() throws {
        let fire = try parse("firecrawl", #"{"success":true,"data":{"remainingCredits":432,"planCredits":1000}}"#)
        XCTAssertEqual(fire.scope, "team_remaining")
        XCTAssertEqual(fire.values.first?.value, "432")
        let tv = try parse("tavily", #"{"key":{"usage":13,"limit":100},"account":{"plan_usage":29}}"#)
        XCTAssertEqual(tv.scope, "key_used")
        XCTAssertEqual(tv.values.first?.value, "13")
        XCTAssertEqual(tv.values.first?.limit, "100")
        for id in ["openai", "anthropic", "mistral", "gemini"] {
            let result = try parse(
                id, id == "gemini" ? #"{"models":[]}"# : #"{"data":[{"id":"untrusted payload"}]}"#)
            XCTAssertEqual(result.scope, "connection")
            XCTAssertTrue(result.values.isEmpty)
        }
    }
    func testClosedOnMalformedOrUnexpectedInput() throws {
        for (id, input) in [
            (
                "deepseek",
                #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"not a number"}]}"#
            ),
            ("deepseek", #"{"is_available":true,"balance_infos":[{"currency":"EUR","total_balance":"12.20"}]}"#),
            ("deepseek", #"{"is_available":true,"balance_infos":[]}"#),
            ("openrouter", #"{"data":{"limit":10,"limit_remaining":null}}"#),
            ("openrouter", #"{"data":{"limit_remaining":true}}"#),
            ("openai", "<html>fixture-key</html>"),
            ("firecrawl", #"{"success":false,"data":{"remainingCredits":500}}"#),
            ("tavily", #"{"key":{"usage":"sensitive"}} "#),
            ("github", "{}"), ("gemini", #"{"error":"reflected-secret"}"#),
        ] {
            XCTAssertThrowsError(try parse(id, input))
        }
        XCTAssertThrowsError(try parse("openai", String(repeating: "x", count: ProbeClient.maximum + 1)))
        for code in [204, 301, 302, 307, 308, 400, 401, 403, 429, 502] {
            XCTAssertThrowsError(try ProbeClient.status(code))
        }
        XCTAssertNoThrow(try ProbeClient.status(200))
    }

    func testOpenCodeGoPlanUsageIsNotMoney() throws {
        let ok = #"{"usage":{"rolling":{"status":"ok","percent":30,"resetsAt":"2026-11-21T15:00:00.000Z"},"weekly":{"status":"rate-limited","percent":100,"resetsAt":"2026-11-23T00:00:00.000Z"},"monthly":{"status":"ok","percent":50,"resetsAt":"2026-12-01T00:00:00Z"},"note":"PRIVATE-REFLECTED"}}"#
        let r = try parse("opencode-go", ok)
        XCTAssertEqual(r.scope, "plan_usage")
        XCTAssertEqual(r.values.map(\.window), ["rolling", "weekly", "monthly"])
        XCTAssertEqual(r.values.map(\.value), ["30", "100", "50"])
        XCTAssertEqual(Set(r.values.map(\.unit)), ["percent"])
        XCTAssertEqual(r.values.map(\.state), ["ok", "rate-limited", "ok"])
        XCTAssertEqual(r.values.first?.resets, 1_795_273_200)
        XCTAssertEqual(r.available, false)
        let encoded = String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
        XCTAssertFalse(encoded.contains("PRIVATE"))
        XCTAssertFalse(encoded.contains("USD") || encoded.contains("CNY") || encoded.contains("balance"))
        let meter = { (status: String, percent: String, reset: String) in
            #"{"usage":{"rolling":{"status":"\#(status)","percent":\#(percent),"resetsAt":"\#(reset)"},"weekly":{"status":"ok","percent":1,"resetsAt":"2026-11-23T00:00:00Z"},"monthly":{"status":"ok","percent":1,"resetsAt":"2026-12-01T00:00:00Z"}}}"#
        }
        let good = "2026-11-21T15:00:00Z"
        for bad in [
            meter("ok", "101", good), meter("ok", "-1", good), meter("ok", "30.5", good), meter("ok", "true", good),
            meter("ok", "\"30\"", good), meter("blocked", "30", good), meter("OK", "30", good),
            meter("ok", "30", "tomorrow"), meter("ok", "30", "2026-11-21 15:00:00"), meter("ok", "30", "2026-11-21T15:00:00+08:00"),
            #"{"usage":{"rolling":{"status":"ok","percent":30,"resetsAt":"2026-11-21T15:00:00Z"}}}"#,
            #"{"type":"error","error":{"type":"EntitlementError","message":"OpenCode Go subscription required."}}"#,
            #"{"usage":[]}"#, #"{"balance":12}"#,
        ] {
            XCTAssertThrowsError(try parse("opencode-go", bad), bad)
        }
    }
    func testKimiBalancePerSite() throws {
        let body = #"{"code":0,"data":{"available_balance":49.59,"voucher_balance":46.58,"cash_balance":3.01},"scode":"0x0","status":true}"#
        let cn = try parse("moonshot-cn", body)
        XCTAssertEqual(cn.scope, "account_balance")
        XCTAssertEqual(cn.values, [Measurement(unit: "CNY", value: "49.59", limit: nil)])
        XCTAssertEqual(cn.available, true)
        XCTAssertEqual(try parse("moonshot", body).values.first?.unit, "USD")
        let empty = try parse("moonshot", #"{"code":0,"data":{"available_balance":-0.5,"voucher_balance":0,"cash_balance":-0.5},"status":true}"#)
        XCTAssertEqual(empty.available, false)
        for bad in [
            #"{"code":1,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"status":true}"#,
            #"{"code":0,"data":{"available_balance":1,"voucher_balance":0,"cash_balance":1},"status":false}"#,
            #"{"code":0,"data":{"available_balance":"1","voucher_balance":0,"cash_balance":1},"status":true}"#,
            #"{"code":0,"data":{"available_balance":1,"cash_balance":1},"status":true}"#,
            #"{"error":{"message":"PRIVATE-REFLECTED","type":"invalid_authentication_error"}}"#,
        ] {
            XCTAssertThrowsError(try parse("moonshot-cn", bad), bad)
        }
    }
    func testCharactersCreditsAndTokens() throws {
        let eleven = try parse("elevenlabs", #"{"tier":"creator","character_count":12400,"character_limit":100000,"status":"active"}"#)
        XCTAssertEqual(eleven.scope, "characters_used")
        XCTAssertEqual(eleven.values, [Measurement(unit: "characters", value: "12400", limit: "100000")])
        for bad in [#"{"character_count":"12","character_limit":100}"#, #"{"character_count":-1,"character_limit":100}"#,
                    #"{"character_count":1.5,"character_limit":100}"#, #"{"detail":{"status":"invalid_api_key"}}"#] {
            XCTAssertThrowsError(try parse("elevenlabs", bad), bad)
        }
        XCTAssertEqual(try parse("stability", #"{"credits":12.5}"#).values.first?.value, "12.5")
        XCTAssertThrowsError(try parse("stability", #"{"credits":"lots"}"#))
        XCTAssertEqual(try parse("cloudflare", #"{"success":true,"result":{"id":"x","status":"active"}}"#).scope, "connection")
        for bad in [#"{"success":true,"result":{"status":"disabled"}}"#, #"{"success":false,"result":{"status":"active"}}"#] {
            XCTAssertThrowsError(try parse("cloudflare", bad), bad)
        }
        XCTAssertEqual(try parse("digitalocean", #"{"account":{"status":"active","email":"PRIVATE"}}"#).values, [])
        XCTAssertThrowsError(try parse("digitalocean", #"{"id":"forbidden"}"#))
        XCTAssertEqual(try parse("replicate", #"{"type":"user","username":"PRIVATE"}"#).scope, "connection")
        XCTAssertThrowsError(try parse("replicate", #"{"type":"admin"}"#))
        XCTAssertEqual(try parse("siliconflow", #"{"object":"list","data":[{"id":"Qwen"}]}"#).scope, "connection")
        XCTAssertEqual(try parse("together", #"{"object":"list","data":[{"id":"x"}]}"#).scope, "connection")
        XCTAssertEqual(try parse("together", #"[{"id":"meta-llama/x","object":"model"}]"#).scope, "connection")
        XCTAssertThrowsError(try parse("together", #"[{"message":"PRIVATE"}]"#))
        XCTAssertThrowsError(try parse("together", #"{"error":{"message":"PRIVATE"}}"#))
        // Only Together accepts a bare array.
        XCTAssertThrowsError(try parse("siliconflow", #"[{"id":"x"}]"#))
        XCTAssertThrowsError(try parse("openai", #"[{"id":"x"}]"#))
        let fw = #"{"models":[{"name":"accounts/fireworks/models/llama","state":"READY"}],"nextPageToken":"abc","totalSize":1}"#
        XCTAssertEqual(try parse("fireworks", fw).scope, "connection")
        for bad in [#"{"data":[{"id":"x"}]}"#, #"{"models":[{"id":1}]}"#, #"{"error":"PRIVATE"}"#, #"[{"name":"x"}]"#] {
            XCTAssertThrowsError(try parse("fireworks", bad), bad)
        }
    }
}
