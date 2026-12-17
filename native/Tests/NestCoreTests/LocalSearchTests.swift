import XCTest
@testable import NestCore

final class LocalSearchTests: XCTestCase {
    func testSearchNotesSubtasksOwnerAndHiddenParents() throws {
        let scope = UUID()
        let raw = Data("""
        [
          {"id":"00000000-0000-4000-8000-000000000411","rev":1,"data":{"id":"00000000-0000-4000-8000-000000000411","type":"task","title":"Поездка","owner":"a","notes":"Купить билеты","subtasks":[{"title":"Паспорт","done":false}]}},
          {"id":"00000000-0000-4000-8000-000000000412","rev":1,"data":{"id":"00000000-0000-4000-8000-000000000412","type":"list","title":"Скрытый список","deleted":true}},
          {"id":"00000000-0000-4000-8000-000000000413","rev":1,"data":{"id":"00000000-0000-4000-8000-000000000413","type":"entry","title":"Билеты","parent":"00000000-0000-4000-8000-000000000412"}},
          {"id":"00000000-0000-4000-8000-000000000414","rev":1,"data":{"id":"00000000-0000-4000-8000-000000000414","type":"event","title":"Поездка Дианы","owner":"d"}}
        ]
        """.utf8)
        let snapshot = try NestEditableSnapshot(scope: scope, rawRead: raw)
        let rows = try NestOfflineProjection.rows(scope: scope, snapshot: snapshot, queue: NestOutbox(scope: scope))
        XCTAssertEqual(NestLocalSearch.find(rows, query: "БИЛЕТЫ паспорт", owner: "a").count, 1)
        XCTAssertEqual(NestLocalSearch.find(rows, query: "поездка", owner: "d", type: "event").count, 1)
        XCTAssertTrue(NestLocalSearch.find(rows, query: "билеты", type: "entry").isEmpty)
        XCTAssertTrue(NestLocalSearch.find(rows, query: "скрытый").isEmpty)
        XCTAssertTrue(NestLocalSearch.find(rows, query: "  ").isEmpty)
    }
}
