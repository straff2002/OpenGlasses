import XCTest
@testable import OpenGlasses

/// Every search service's reply is read into the same shape (Plan IZ P0).
final class SearchResultSetTests: XCTestCase {

    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    // MARK: - Fixtures, in each service's own shape

    private let perplexity = """
    {"choices":[{"message":{"role":"assistant","content":"Whittaker's Dark Ghana 250g is about $6.50 in New Zealand supermarkets."}}],
     "citations":["https://www.countdown.co.nz/shop/productdetails?stockcode=281739"],
     "search_results":[
       {"title":"Whittaker's Dark Ghana 250g | Countdown","url":"https://www.countdown.co.nz/shop/productdetails?stockcode=281739","snippet":"Whittaker's Dark Ghana 250g $6.50"},
       {"title":"Whittaker's Dark Ghana Block 250g - New World","url":"https://www.newworld.co.nz/shop/product/5002650","date":"2026-10-01"}]}
    """

    private let perplexityCitationsOnly = """
    {"choices":[{"message":{"content":"About $6.50."}}],
     "citations":["https://www.countdown.co.nz/a","https://www.newworld.co.nz/b"]}
    """

    private let tavily = """
    {"answer":"It costs about $6.50.",
     "results":[
       {"title":"Whittaker's Dark Ghana 250g","url":"https://www.paknsave.co.nz/shop/product/5002650","content":"Whittaker's Dark Ghana 72% Cocoa Block 250g. $6.29 ea.","score":0.91},
       {"title":"No address","content":"dropped"}]}
    """

    private let brave = """
    {"web":{"results":[
       {"title":"Whittaker&#x27;s <strong>Dark Ghana</strong> 250g","url":"https://www.countdown.co.nz/p/281739",
        "description":"<strong>Whittaker&#x27;s</strong> Dark Ghana 250g &amp; more. $6.50","profile":{"name":"Countdown"}}]}}
    """

    private let searxng = """
    {"results":[
       {"title":"Whittaker's Dark Ghana 250g","url":"https://www.thewarehouse.co.nz/p/R123.html","content":"Shop <b>Whittaker's</b> online. $5.99","engine":"duckduckgo"}]}
    """

    private let duckDuckGo = """
    {"Heading":"Whittaker's","AbstractText":"Whittaker's is a New Zealand confectionery manufacturer.",
     "AbstractURL":"https://en.wikipedia.org/wiki/Whittaker%27s","AbstractSource":"Wikipedia","Answer":"",
     "RelatedTopics":[
       {"Text":"Chocolate - a food made from cacao","FirstURL":"https://duckduckgo.com/Chocolate"},
       {"Name":"Brands","Topics":[{"Text":"nested","FirstURL":"https://duckduckgo.com/nested"}]}]}
    """

    // MARK: - Each service → the same shape

    func testPerplexityKeepsItsAnswerApartFromItsPages() throws {
        let set = SearchResultSet.perplexity(try json(perplexity))
        XCTAssertEqual(set.backend, .perplexity)
        XCTAssertEqual(set.answer, "Whittaker's Dark Ghana 250g is about $6.50 in New Zealand supermarkets.")
        XCTAssertEqual(set.results, [
            .init(title: "Whittaker's Dark Ghana 250g | Countdown",
                  url: "https://www.countdown.co.nz/shop/productdetails?stockcode=281739",
                  snippet: "Whittaker's Dark Ghana 250g $6.50"),
            .init(title: "Whittaker's Dark Ghana Block 250g - New World",
                  url: "https://www.newworld.co.nz/shop/product/5002650"),
        ])
    }

    func testPerplexityFallsBackToBareCitations() throws {
        let set = SearchResultSet.perplexity(try json(perplexityCitationsOnly))
        XCTAssertEqual(set.results.map(\.url), ["https://www.countdown.co.nz/a", "https://www.newworld.co.nz/b"])
        XCTAssertEqual(set.results.map(\.title), ["", ""])
    }

    func testTavilyReadsContentAsTheSnippetAndDropsAResultWithNoAddress() throws {
        let set = SearchResultSet.tavily(try json(tavily))
        XCTAssertEqual(set.backend, .tavily)
        XCTAssertEqual(set.answer, "It costs about $6.50.")
        XCTAssertEqual(set.results, [
            .init(title: "Whittaker's Dark Ghana 250g", url: "https://www.paknsave.co.nz/shop/product/5002650",
                  snippet: "Whittaker's Dark Ghana 72% Cocoa Block 250g. $6.29 ea."),
        ])
    }

    func testBraveLosesItsMarkupAndKeepsTheSiteName() throws {
        let set = SearchResultSet.brave(try json(brave))
        XCTAssertEqual(set.backend, .brave)
        XCTAssertNil(set.answer)
        XCTAssertEqual(set.results, [
            .init(title: "Whittaker's Dark Ghana 250g", url: "https://www.countdown.co.nz/p/281739",
                  snippet: "Whittaker's Dark Ghana 250g & more. $6.50", siteName: "Countdown"),
        ])
    }

    func testSearXNGLosesItsMarkup() throws {
        let set = SearchResultSet.searxng(try json(searxng))
        XCTAssertEqual(set.backend, .searxng)
        XCTAssertEqual(set.results, [
            .init(title: "Whittaker's Dark Ghana 250g", url: "https://www.thewarehouse.co.nz/p/R123.html",
                  snippet: "Shop Whittaker's online. $5.99"),
        ])
    }

    func testDuckDuckGoGivesItsAbstractAndTheTopicsThatHaveAnAddress() throws {
        let set = SearchResultSet.duckDuckGo(try json(duckDuckGo))
        XCTAssertEqual(set.backend, .duckDuckGo)
        XCTAssertEqual(set.answer, "Whittaker's is a New Zealand confectionery manufacturer.")
        XCTAssertEqual(set.results, [
            .init(title: "Whittaker's", url: "https://en.wikipedia.org/wiki/Whittaker%27s",
                  snippet: "Whittaker's is a New Zealand confectionery manufacturer.", siteName: "Wikipedia"),
            .init(url: "https://duckduckgo.com/Chocolate", snippet: "Chocolate - a food made from cacao"),
        ])
    }

    func testAnEmptyOrUnexpectedReplyIsAnEmptySet() {
        for set in [SearchResultSet.perplexity([:]), .tavily(["results": "nope"]), .brave(["web": []]),
                    .searxng([:]), .duckDuckGo(["Answer": 4])] {
            XCTAssertTrue(set.isEmpty, "\(set.backend)")
        }
    }

    // MARK: - Prices come from pages, never from the written answer

    func testAnAnswerAloneYieldsNoPrice() {
        let set = SearchResultSet(backend: .tavily, answer: "It costs $6.50 at Countdown.", results: [])
        XCTAssertEqual(PriceExtractor.observations(in: set, homeCurrency: "NZD", now: Date(timeIntervalSince1970: 0)), [])
    }

    func testBareCitationsYieldNoPriceEvenWhenTheAnswerNamesOne() throws {
        let set = SearchResultSet.perplexity(try json(perplexityCitationsOnly))
        XCTAssertEqual(PriceExtractor.observations(in: set, homeCurrency: "NZD", now: Date(timeIntervalSince1970: 0)), [])
    }

    func testEveryServiceShapeFeedsTheSameExtractor() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sets = [SearchResultSet.perplexity(try json(perplexity)), .tavily(try json(tavily)),
                    .brave(try json(brave)), .searxng(try json(searxng)), .duckDuckGo(try json(duckDuckGo))]
        let priced = sets.map { PriceExtractor.observations(in: $0, homeCurrency: "NZD", now: now).map { "\($0.store) \($0.amount)" } }
        XCTAssertEqual(priced, [["Countdown 6.5"], ["Paknsave 6.29"], ["Countdown 6.5"], ["Thewarehouse 5.99"], []])
    }
}
