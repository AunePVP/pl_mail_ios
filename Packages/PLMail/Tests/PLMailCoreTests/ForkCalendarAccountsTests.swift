import Foundation
import JMAPKit
import JMAPTestSupport
import Testing

@testable import PLMailCore

// FORK (FORK.md 7): calendars from every account that holds one.
//
// Since server v0.5.0 (pl_mail#923) a calendar is published under the account
// it belongs to — a mail account, a connection's own account, or `local` — and
// a calendar method answers for the account it was asked in alone. These tests
// pin what follows from that: every such account is read, each row is filed
// under the account that answered, a write goes to the account its calendar or
// event is in, and an account with no mailbox is not a mail account.

/// A plMail from v0.5.0, as far as the calendar is concerned: one mail account
/// `7` with its own calendar `3`, and the mail-less `local` with calendar `1`.
private enum FakeCalendarServer {
    static let session = """
        {
          "capabilities": {
            "urn:ietf:params:jmap:core": {
              "maxSizeUpload": 50000000, "maxConcurrentUpload": 4,
              "maxSizeRequestObject": 10000000, "maxConcurrentRequests": 4,
              "maxCallsInRequest": 32, "maxObjectsInGet": 500,
              "maxObjectsInSet": 500, "collationAlgorithms": []
            },
            "urn:ietf:params:jmap:calendars": {}
          },
          "accounts": {
            "7": {
              "name": "me@example.test", "isPersonal": true, "isReadOnly": false,
              "accountCapabilities": {
                "urn:ietf:params:jmap:mail": {},
                "urn:ietf:params:jmap:calendars": { "maxCalendarsPerEvent": 1 }
              }
            },
            "local": {
              "name": "plMail", "isPersonal": true, "isReadOnly": false,
              "accountCapabilities": {
                "urn:ietf:params:jmap:calendars": { "maxCalendarsPerEvent": 1 },
                "urn:ietf:params:jmap:tasks": { "maxTaskListsPerTask": 1 },
                "urn:ietf:params:jmap:contacts": { "maxAddressBooksPerCard": 1 }
              }
            }
          },
          "primaryAccounts": {
            "urn:ietf:params:jmap:mail": "7",
            "urn:ietf:params:jmap:calendars": "local"
          },
          "username": "me@example.test",
          "apiUrl": "https://nas.local/jmap/api",
          "downloadUrl": "https://nas.local/d/{accountId}/{blobId}/{name}",
          "uploadUrl": "https://nas.local/u/{accountId}",
          "eventSourceUrl": "https://nas.local/es",
          "state": "1"
        }
        """

    static var rights: [String: Any] {
        [
            "mayReadItems": true, "mayAddItems": true, "mayUpdateAll": true,
            "mayRemoveItems": true, "mayDelete": false,
        ]
    }

    /// The calendar each account holds, and the one event on it.
    static func calendar(of account: String) -> [String: Any] {
        account == "local"
            ? [
                "id": "1", "name": "Personal", "sortOrder": 0, "isDefault": true,
                "timeZone": "Europe/Berlin", "myRights": rights,
            ]
            : [
                "id": "3", "name": "Work", "sortOrder": 1, "isDefault": false,
                "timeZone": "Europe/Berlin", "myRights": rights,
            ]
    }

    static func event(of account: String) -> [String: Any] {
        account == "local"
            ? [
                "id": "51", "uid": "b@plmail", "calendarIds": ["1": true], "title": "Dentist",
                "start": "2026-08-04T10:00:00", "duration": "PT1H", "timeZone": "Europe/Berlin",
                "status": "confirmed", "plmail.org:isRecurring": false,
            ]
            : [
                "id": "41", "uid": "a@plmail", "calendarIds": ["3": true], "title": "Standup",
                "start": "2026-08-03T09:00:00", "duration": "PT15M",
                "timeZone": "Europe/Berlin", "status": "confirmed",
                "plmail.org:isRecurring": false,
            ]
    }

    /// Answers each call for the account it names, as the server does.
    static func answer(_ body: Data) throws -> Data {
        let request = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        let calls = request?["methodCalls"] as? [[Any]] ?? []
        var responses: [[Any]] = []

        for call in calls {
            guard call.count == 3, let name = call[0] as? String,
                let arguments = call[1] as? [String: Any], let callID = call[2] as? String
            else { continue }

            responses.append([name, result(of: name, arguments), callID])
        }

        return try JSONSerialization.data(
            withJSONObject: ["methodResponses": responses, "sessionState": "1"])
    }

    private static func result(of name: String, _ arguments: [String: Any]) -> [String: Any] {
        let account = arguments["accountId"] as? String ?? ""
        let held = event(of: account)
        let heldID = held["id"] as? String ?? ""

        switch name {
        case "Calendar/get":
            return [
                "accountId": account, "state": "s1", "list": [calendar(of: account)],
                "notFound": [String](),
            ]
        case "CalendarEvent/query":
            return [
                "accountId": account, "queryState": "s1", "canCalculateChanges": false,
                "position": 0, "ids": [heldID], "total": 1, "limit": 100,
            ]
        case "CalendarEvent/get":
            return ["accountId": account, "state": "s1", "list": [held], "notFound": [String]()]
        default:
            let created = (arguments["create"] as? [String: Any] ?? [:]).mapValues { _ in
                ["id": "97"] as [String: Any]
            }
            let updated = (arguments["update"] as? [String: Any] ?? [:]).mapValues { _ in
                NSNull()
            }

            return [
                "accountId": account, "newState": "s2", "created": created,
                "notCreated": [String: Any](), "updated": updated,
                "notUpdated": [String: Any](), "destroyed": arguments["destroy"] ?? [String](),
                "notDestroyed": [String: Any](),
            ]
        }
    }

    static func transport() -> MockTransport {
        MockTransport { request in
            let isDiscovery = request.url?.path().contains(".well-known") == true
            let body = try isDiscovery ? Data(session.utf8) : answer(request.httpBody ?? Data())

            return (body, MockTransport.response(for: request))
        }
    }

    /// Every method call a transport was sent, in order, as (name, arguments).
    static func calls(sentTo transport: MockTransport) -> [(name: String, arguments: [String: Any])]
    {
        transport.recorded.flatMap { recorded -> [(name: String, arguments: [String: Any])] in
            guard let body = recorded.body,
                let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                let calls = json["methodCalls"] as? [[Any]]
            else { return [] }

            return calls.compactMap { call in
                guard call.count == 3, let name = call[0] as? String,
                    let arguments = call[1] as? [String: Any]
                else { return nil }

                return (name: name, arguments: arguments)
            }
        }
    }
}

@Suite("Calendars from every account")
struct ForkCalendarAccountsTests {
    private let workKey = "nas.local/7"
    private let localKey = "nas.local/local"

    private func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func makeStore() -> CalendarStore {
        CalendarStore(modelContainer: MailStack.makeContainer(inMemory: true))
    }

    private func window(month: Int) throws -> CalendarWindow {
        try #require(
            CalendarWindow(
                from: CalendarDay(year: 2026, month: month, day: 1),
                to: CalendarDay(year: 2026, month: month + 1, day: 1)))
    }

    @MainActor
    private func makeService(
        _ transport: MockTransport, store: CalendarStore
    ) throws -> CalendarService {
        CalendarService(
            client: JMAPClient(
                discoveryURL: try #require(URL(string: "https://nas.local/.well-known/jmap")),
                credential: .appPassword("plmail_" + String(repeating: "a", count: 64)),
                transport: transport
            ),
            store: store,
            serverID: "nas.local",
            availability: CalendarAvailability(store: store),
            zone: { .gmt },
            today: { CalendarDay(year: 2026, month: 8, day: 10) }
        )
    }

    private func draft(in calendar: String) throws -> EventDraft {
        EventDraft(
            calendarID: CalendarID(calendar),
            title: "Lunch",
            start: try #require(LocalDateTime(rawValue: "2026-08-05T12:00:00")),
            duration: EventDuration(minutes: 30)
        )
    }

    // MARK: - Reading

    @Test("a refresh asks every calendar account, in one request, and files each under its own key")
    @MainActor
    func refreshReadsEveryAccount() async throws {
        let store = makeStore()
        let transport = FakeCalendarServer.transport()
        let service = try makeService(transport, store: store)

        let outcome = await service.refresh(try window(month: 8))

        guard case .refreshed(let summary) = outcome else {
            Issue.record("expected a refresh, got \(outcome)")
            return
        }

        // Two accounts, five calls each, one round trip.
        #expect(summary.requests == 1)
        #expect(summary.series == 2)
        #expect(summary.occurrences == 2)

        let calls = FakeCalendarServer.calls(sentTo: transport)

        #expect(calls.count == 10)
        #expect(
            calls.filter { $0.name == "Calendar/get" }
                .compactMap { $0.arguments["accountId"] as? String } == ["7", "local"])

        // One list, in sidebar order, each calendar knowing its account.
        #expect(service.calendars.map(\.name) == ["Personal", "Work"])
        #expect(service.calendars.map(\.accountKey) == [localKey, workKey])
        #expect(service.clusters.count == 2)
        #expect(service.seriesByID[CalendarEventID("41")]?.accountKey == workKey)
        #expect(service.seriesByID[CalendarEventID("51")]?.accountKey == localKey)

        #expect(try await store.calendars(accountKey: workKey).map(\.name) == ["Work"])
        #expect(try await store.calendars(accountKey: localKey).map(\.name) == ["Personal"])
        #expect(try await store.storedAccountKeys() == [workKey, localKey])
    }

    @Test("the availability probe lists every calendar account and nominates the server's choice")
    @MainActor
    func availabilityListsEveryAccount() async throws {
        let availability = CalendarAvailability(store: makeStore())
        let session: Session = try decode(FakeCalendarServer.session)

        await availability.refresh(session: session)

        #expect(availability.isAvailable)
        #expect(availability.accountIDs == [AccountID("7"), AccountID("local")])
        #expect(availability.accountID == AccountID("local"))
        // Not published under the IETF URN: the client's own floor stands.
        #expect(availability.maxEventsInGet == CalendarEventGet.maxEventsInGet)

        availability.forgetSession()

        #expect(availability.accountIDs.isEmpty)
    }

    // MARK: - Writing

    @Test("a create goes to the account its calendar is in")
    @MainActor
    func createGoesToTheCalendarsAccount() async throws {
        let transport = FakeCalendarServer.transport()
        let service = try makeService(transport, store: makeStore())
        await service.show(try window(month: 8))

        #expect(await service.create(try draft(in: "1")) == .saved(CalendarEventID("97")))
        #expect(await service.create(try draft(in: "3")) == .saved(CalendarEventID("97")))

        let sets = FakeCalendarServer.calls(sentTo: transport)
            .filter { $0.name == "CalendarEvent/set" }

        #expect(sets.compactMap { $0.arguments["accountId"] as? String } == ["local", "7"])
        // A calendar no account holds has no account to address.
        #expect(await service.create(try draft(in: "999")) == .noCalendar)
    }

    @Test("an update and a delete go to the account the event is in, also when it moves")
    @MainActor
    func writesGoToTheEventsAccount() async throws {
        let transport = FakeCalendarServer.transport()
        let service = try makeService(transport, store: makeStore())
        await service.show(try window(month: 8))

        // Event 41 is in account 7; the draft moves it to `local`'s calendar.
        // The update is still account 7's to carry.
        #expect(
            await service.update(CalendarEventID("41"), to: try draft(in: "1"))
                == .saved(CalendarEventID("41")))
        #expect(await service.delete(CalendarEventID("51")) == .deleted)

        let sets = FakeCalendarServer.calls(sentTo: transport)
            .filter { $0.name == "CalendarEvent/set" }

        #expect(sets.compactMap { $0.arguments["accountId"] as? String } == ["7", "local"])

        let update = try #require(sets.first?.arguments["update"] as? [String: Any])
        let patch = try #require(update["41"] as? [String: Any])

        #expect(patch["calendarIds"] as? [String: Bool] == ["1": true])
        #expect(sets.last?.arguments["destroy"] as? [String] == ["51"])
    }

    // MARK: - The cache of a device that last saw a server before v0.5.0

    /// Before v0.5.0 one account answered for every calendar, so everything
    /// was filed under it. The same events now arrive under the account that
    /// owns them, and the old rows must not be drawn beside them.
    @Test("rows an account no longer answers for are dropped, in every window")
    @MainActor
    func staleRowsAreDropped() async throws {
        let store = makeStore()

        // Account 7 as an old server left it: both calendars, and an event of
        // each in a month this test never refreshes.
        let calendars: [JMAPCalendar] = try decode(
            #"[{"id":"1","name":"Personal"},{"id":"3","name":"Work"}]"#)
        try await store.replaceCalendars(calendars, accountKey: workKey)

        let september: [CalendarEvent] = try decode(
            """
            [{"id":"52","calendarIds":{"1":true},"title":"Haircut",
              "start":"2026-09-08T10:00:00","duration":"PT1H"},
             {"id":"43","calendarIds":{"3":true},"title":"Review",
              "start":"2026-09-07T09:00:00","duration":"PT15M"}]
            """)
        try await store.upsertSeries(september, accountKey: workKey)
        try await store.replaceOccurrences(
            september, in: try window(month: 9), accountKey: workKey, zone: .gmt)

        // And an account that held calendars and holds none now.
        let gone: [JMAPCalendar] = try decode(#"[{"id":"8","name":"Old"}]"#)
        try await store.replaceCalendars(gone, accountKey: "nas.local/9")
        // Another server's rows are not this refresh's to judge.
        try await store.replaceCalendars(gone, accountKey: "other.local/9")

        let service = try makeService(FakeCalendarServer.transport(), store: store)
        await service.refresh(try window(month: 8))

        let left = try await store.occurrences(in: try window(month: 9), accountKey: workKey)

        // Calendar 3 is still account 7's, so its event stays; calendar 1 is
        // `local`'s now, so the copy filed under account 7 goes.
        #expect(left.map(\.title) == ["Review"])
        #expect(try await store.series(id: CalendarEventID("52"), accountKey: workKey) == nil)
        #expect(try await store.series(id: CalendarEventID("43"), accountKey: workKey) != nil)
        #expect(try await store.calendars(accountKey: workKey).map(\.name) == ["Work"])
        #expect(try await store.calendars(accountKey: "nas.local/9").isEmpty)
        #expect(try await store.calendars(accountKey: "other.local/9").map(\.name) == ["Old"])
    }

    @Test("occurrences are read across the accounts named, and across all when none is")
    func occurrencesAcrossAccounts() async throws {
        let store = makeStore()
        let august = try window(month: 8)

        let work: [CalendarEvent] = try decode(
            #"[{"id":"41","title":"Standup","start":"2026-08-03T09:00:00","duration":"PT15M"}]"#)
        let local: [CalendarEvent] = try decode(
            #"[{"id":"51","title":"Dentist","start":"2026-08-04T10:00:00","duration":"PT1H"}]"#)

        try await store.replaceOccurrences(work, in: august, accountKey: workKey, zone: .gmt)
        try await store.replaceOccurrences(local, in: august, accountKey: localKey, zone: .gmt)

        #expect(
            try await store.occurrences(in: august, accountKeys: [workKey, localKey])
                .map(\.title) == ["Standup", "Dentist"])
        #expect(
            try await store.occurrences(in: august, accountKeys: [localKey]).map(\.title)
                == ["Dentist"])
        #expect(try await store.occurrences(in: august, accountKeys: []).count == 2)
        #expect(
            try await store.allOccurrences(accountKeys: [workKey, localKey]).count == 2)
    }

    // MARK: - Mail

    /// `local` and each connection are JMAP accounts with no mailbox. As a
    /// mail account one would be a row in the sidebar whose every sync fails
    /// with `accountNotFound`.
    @Test("an account without the mail capability does not become a mail account")
    func mailLessAccountIsNotSynced() async throws {
        let store = SyncStore(modelContainer: MailStack.makeContainer(inMemory: true))
        let session: Session = try decode(FakeCalendarServer.session)

        let accounts = try await store.syncAccounts(session: session, serverID: "nas.local")

        #expect(accounts.map(\.accountKey) == [workKey])
    }
}
