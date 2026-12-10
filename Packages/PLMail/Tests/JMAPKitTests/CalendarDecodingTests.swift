import Foundation
import Testing

@testable import JMAPKit

/// Every fixture here was captured verbatim from a running plMail server and
/// is shared with the Android client, so a shape that decodes here is a shape
/// that exists — which is the whole point of this phase. Nothing in the
/// calendar layer has a UI yet; these tests are what the UI will be allowed to
/// assume.
@Suite("Calendar wire decoding")
struct CalendarDecodingTests {

    // MARK: - Session

    /// The client rule for finding the calendar accounts is "every account
    /// whose `accountCapabilities` carry the calendars URN". `primaryAccounts`
    /// names one of them, the one a new event goes to, but
    /// `accountCapabilities` is what the methods themselves answer for.
    ///
    /// FORK (FORK.md 7): the fixture is a Session as server v0.5.0 publishes
    /// it — each calendar under the account it belongs to, and a `local`
    /// account that holds no mail. It was one account carrying every calendar
    /// under the vendor URN.
    @Test("every account that holds a calendar advertises calendars, the mail-less one too")
    func calendarAccountDiscovery() throws {
        let session: [String: JSONValue] = try Fixture.decode("session-calendars")
        let accounts = try #require(session["accounts"]?.objectValue)

        let calendarAccounts = accounts.filter { _, account in
            account.objectValue?["accountCapabilities"]?
                .objectValue?[Capability.calendars.rawValue] != nil
        }

        #expect(accounts.count == 3)
        #expect(calendarAccounts.keys.sorted() == ["1", "2", "local"])
        // Nothing is published under the vendor URN any more.
        #expect(
            accounts.values.contains { account in
                account.objectValue?["accountCapabilities"]?
                    .objectValue?["urn:plmail:params:jmap:calendars"] != nil
            } == false)

        // The top-level capability is an empty object: its *presence* is the
        // "this instance has calendars" signal, so a client testing its
        // contents would decide a server with calendars has none.
        #expect(
            session["capabilities"]?.objectValue?[Capability.calendars.rawValue] == .object([:]))
    }

    /// What the draft's account capability says, and what it no longer does.
    /// `materialisedHorizon` is a pair of opaque PHP relative-date expressions
    /// to display and never parse. The vendor object's `maxEventsInGet` is not
    /// published under the IETF URN, where the get ceiling is core's 500 — so
    /// a pager keeps to ``CalendarEventGet/maxEventsInGet``, which is under it.
    @Test("the account capability publishes one calendar per event and the horizon")
    func calendarAccountCapability() throws {
        let session: [String: JSONValue] = try Fixture.decode("session-calendars")
        let capability = try #require(
            session["accounts"]?.objectValue?["local"]?
                .objectValue?["accountCapabilities"]?
                .objectValue?[Capability.calendars.rawValue]?.objectValue
        )

        #expect(capability["maxCalendarsPerEvent"] == .int(1))
        #expect(capability["maxEventsInGet"] == nil)
        #expect(capability["mayCreateCalendar"] == .bool(false))
        #expect(
            capability["materialisedHorizon"]
                == .object(["past": .string("-1 year"), "future": .string("+2 years")]))

        let typed = try Fixture.decode("session-calendars", as: Session.self)
        let local = try #require(typed.accounts[AccountID("local")]?.accountCapabilities.calendars)

        #expect(local.maxEventsInGet == nil)
        #expect(local.mayCreateCalendar == false)
        #expect(local.materialisedHorizon?.past == "-1 year")
        #expect(local.materialisedHorizon?.future == "+2 years")
        #expect(CalendarEventGet.maxEventsInGet <= typed.capabilities.core.maxObjectsInGet)
    }

    /// The Session object itself still decodes with calendars advertised — a
    /// server that grew a capability must not break a client that has not
    /// modelled it.
    @Test("a session advertising calendars still decodes as a Session")
    func sessionStillDecodes() throws {
        let session = try Fixture.decode("session-calendars", as: Session.self)

        #expect(session.username == "e2e@plmail.test")
        #expect(session.accounts.count == 3)
        #expect(session.primaryMailAccountID == AccountID("1"))
        #expect(session.capabilities.calendars != nil)
    }

    /// FORK (FORK.md 7): since server v0.5.0 each calendar is in the account
    /// it belongs to and a method answers for that account alone, so the
    /// client reads every account that lists the capability. The nominated
    /// one is where a new event goes when nobody chose.
    @Test("calendars are read from every account that lists them")
    func everyCalendarAccountIsRead() throws {
        let session = try Fixture.decode("session-calendars", as: Session.self)

        #expect(
            session.calendarAccountIDs
                == [AccountID("1"), AccountID("2"), AccountID("local")])
        #expect(session.calendarAccountID == AccountID("local"))
    }

    /// FORK (FORK.md 7): `local` — and each CalDAV or CardDAV connection —
    /// is a JMAP account with no mailbox. Listed as a mail account it would
    /// be a row in the sidebar whose every mail call answers
    /// `accountNotFound`.
    @Test("an account without the mail capability is not a mail account")
    func mailLessAccountsAreNotMailAccounts() throws {
        let session = try Fixture.decode("session-calendars", as: Session.self)

        #expect(session.accounts[AccountID("local")]?.accountCapabilities.mail == nil)
        #expect(session.orderedAccounts.map(\.id) == [AccountID("1"), AccountID("2")])
    }

    /// A server before v0.5.0 answers the IETF URN from one account, the one
    /// that holds every calendar — and that is then the only one read.
    @Test("a server with one calendar account is read from that account alone")
    func oneCalendarAccount() throws {
        let session = try JSONDecoder().decode(
            Session.self,
            from: Data(
                """
                {
                  "capabilities": {
                    "urn:ietf:params:jmap:core": {
                      "maxSizeUpload": 1, "maxConcurrentUpload": 1,
                      "maxSizeRequestObject": 1, "maxConcurrentRequests": 1,
                      "maxCallsInRequest": 32, "maxObjectsInGet": 500,
                      "maxObjectsInSet": 500, "collationAlgorithms": []
                    },
                    "urn:plmail:params:jmap:calendars": {},
                    "urn:ietf:params:jmap:calendars": {}
                  },
                  "accounts": {
                    "7": {
                      "name": "me@example.test", "isPersonal": true, "isReadOnly": false,
                      "accountCapabilities": {
                        "urn:ietf:params:jmap:mail": {},
                        "urn:plmail:params:jmap:calendars": { "maxEventsInGet": 100 },
                        "urn:ietf:params:jmap:calendars": { "maxCalendarsPerEvent": 1 }
                      }
                    },
                    "8": {
                      "name": "other@example.test", "isPersonal": true, "isReadOnly": false,
                      "accountCapabilities": { "urn:ietf:params:jmap:mail": {} }
                    }
                  },
                  "primaryAccounts": {
                    "urn:ietf:params:jmap:mail": "7",
                    "urn:plmail:params:jmap:calendars": "7",
                    "urn:ietf:params:jmap:calendars": "7"
                  },
                  "username": "me@example.test",
                  "apiUrl": "https://nas.local/jmap/api",
                  "downloadUrl": "https://nas.local/d/{accountId}/{blobId}/{name}",
                  "uploadUrl": "https://nas.local/u/{accountId}",
                  "eventSourceUrl": "https://nas.local/es",
                  "state": "1"
                }
                """.utf8))

        #expect(session.calendarAccountIDs == [AccountID("7")])
        #expect(session.calendarAccountID == AccountID("7"))
        #expect(session.orderedAccounts.count == 2)
    }

    // MARK: - Calendar/get

    @Test("Calendar/get decodes the whole list, its rights and its hex colour")
    func calendarGet() throws {
        let result = try calendars(from: "calendar-get")

        #expect(result.state == CalendarEventSet.fixedState)
        #expect(result.notFound.isEmpty)
        #expect(result.list.count == 3)

        let personal = result.list[0]

        #expect(personal.id == CalendarID("10542"))
        #expect(personal.name == "Personal")
        // `#rrggbb`, not the Tailwind token a Mailbox carries.
        #expect(personal.color == "#2563eb")
        #expect(personal.isDefault == true)
        #expect(personal.isVisible == true)
        #expect(personal.timeZone == "Europe/Berlin")
        #expect(personal.role == .default)
        #expect(personal.isSynced == false)

        // The four write gates agree because they are one gate server-side;
        // mayDelete is about the calendar and is false even on the default one.
        #expect(personal.myRights?.mayAddItems == true)
        #expect(personal.myRights?.mayUpdateAll == true)
        #expect(personal.myRights?.mayRemoveItems == true)
        #expect(personal.myRights?.mayDelete == false)

        #expect(result.list[1].role == .account)
    }

    /// FORK (FORK.md 7): under the IETF URN the server publishes the draft's
    /// rights beside plMail's and marks each calendar subscribed. plMail's own
    /// rights are still there and still the ones read.
    @Test("the draft's rights sit beside plMail's own, which are the ones read")
    func calendarGetCarriesTheDraftsRights() throws {
        let envelope: [String: JSONValue] = try Fixture.decode("calendar-get")

        guard case .array(let responses)? = envelope["methodResponses"],
            case .array(let call)? = responses.first,
            call.count > 1,
            case .array(let list)? = call[1].objectValue?["list"],
            let first = list.first?.objectValue
        else {
            Issue.record("calendar-get.json is not a Calendar/get response")
            return
        }

        let rights = try #require(first["myRights"]?.objectValue)

        #expect(rights["mayWriteAll"] == .bool(true))
        #expect(rights["mayReadFreeBusy"] == .bool(true))
        #expect(rights["mayAddItems"] == .bool(true))
        #expect(first["isSubscribed"] == .bool(true))
        #expect(try calendars(from: "calendar-get").list.allSatisfy(\.isWritable))
    }

    /// The default is read off `isDefault`, not off `role == "default"`: the
    /// role vocabulary is open, and a second role meaning the same thing would
    /// silently take over.
    @Test("the default and writable calendars come from the flags, not the role")
    func calendarHelpers() throws {
        let result = try calendars(from: "calendar-get")

        #expect(result.defaultCalendar?.id == CalendarID("10542"))
        #expect(result.writableCalendars.count == 3)
    }

    /// An unrecognised role degrades rather than failing the whole `Calendar/get`
    /// it arrived in — a client that crashed on a role added next release would
    /// lose every calendar, not one.
    @Test("an unknown calendar role decodes as unknown rather than failing")
    func openRoleVocabulary() {
        #expect(CalendarRole(rawValue: "shared") == .other("shared"))
        #expect(CalendarRole(rawValue: "remote") == .remote)
    }

    // MARK: - CalendarEvent/query, collapsed

    @Test("a collapsed query answers one id per series, with no delta path")
    func collapsedQuery() throws {
        let results = try results(from: "event-query-get")
        let query = try results.result(
            of: CallHandle<CalendarEventQuery>(callID: CallID(rawValue: "q0")))

        #expect(query.queryState == CalendarEventSet.fixedState)
        // There is no CalendarEvent/queryChanges; a list is refreshed by
        // re-running the query and by nothing else.
        #expect(query.canCalculateChanges == false)
        #expect(query.position == 0)
        #expect(query.total == 4)
        #expect(query.limit == 500)
        #expect(
            query.ids == [
                CalendarEventID("10867"), CalendarEventID("10865"),
                CalendarEventID("10868"), CalendarEventID("10866"),
            ])

        // Collapsed, every id is a plain series id — nothing carries the
        // occurrence spelling.
        #expect(query.ids.allSatisfy { $0.rawValue.contains("_") == false })
    }

    @Test("a series decodes with its local start, its UTC stamps and its rule")
    func collapsedSeries() throws {
        let standup = try #require(try events(from: "event-query-get").first)

        #expect(standup.id == CalendarEventID("10867"))
        #expect(standup.uid == "df7a06897f850359167280505e68e0ef@plmail")
        #expect(standup.type == "Event")
        // Read down from the draft's `calendarIds` map, `{"10542": true}`.
        #expect(standup.calendarID == CalendarID("10542"))
        #expect(standup.title == "Team-Standup")
        #expect(standup.duration == "PT15M")
        #expect(standup.timeZone == "Europe/Berlin")
        #expect(standup.status == .confirmed)
        #expect(standup.privacy == .public)
        #expect(standup.sequence == 0)

        // FORK (FORK.md 7): the draft's shape carries neither `kind` nor
        // `source`, so nothing here can tell an extracted event from a typed
        // one until the server publishes them again.
        #expect(standup.source == nil)
        #expect(standup.kind == nil)
        #expect(standup.isExtracted == false)

        // A local wall clock with no offset and no Z...
        #expect(standup.start == LocalDateTime(rawValue: "2026-08-03T10:00:00"))
        // ...beside two Z-suffixed instants. Different types, on one object.
        #expect(standup.created?.date == UTCDate.parse("2026-08-05T21:10:21Z"))
        #expect(standup.created == standup.updated)

        // One `recurrenceRule` object, not RFC 8984's list.
        let rule = try #require(standup.recurrenceRule)

        #expect(rule.frequency == "weekly")
        // Lower case, not the upper-case iCalendar spelling.
        #expect(rule.byDay?.map(\.day) == ["mo", "we", "fr"])
    }

    /// `isRecurring` is derived server-side and is a different claim from
    /// "carries a rule". Reading the rule instead is wrong exactly on the
    /// imported events a user is most likely to notice.
    ///
    /// It travels as `plmail.org:isRecurring`: the draft has no word for it,
    /// so it is a vendor property (FORK.md 7).
    @Test("isRecurring is read from plmail.org:isRecurring, never inferred from the rule")
    func isRecurringIsDerived() throws {
        let list = try events(from: "event-query-get")

        #expect(list[0].isRecurring == true)
        #expect(list[0].recurrenceRule != nil)

        // The dentist has no rule and does not recur — the two agree here, and
        // this pins that the client reads the published flag either way.
        #expect(list[1].isRecurring == false)
        #expect(list[1].recurrenceRule == nil)
    }

    /// FORK (FORK.md 7): the shape the vendor URN answered in is not read any
    /// more. An object in it decodes — every property is optional — and comes
    /// out with no calendar, no rule and no series, which is what tells a
    /// regression to the old names from a working build.
    @Test("the vendor shape's names are not read")
    func vendorShapeIsNotRead() throws {
        let event = try JSONDecoder().decode(
            CalendarEvent.self,
            from: Data(
                """
                {"id":"42_1","calendarId":"3","seriesId":"42","isRecurring":true,
                 "recurrenceRules":[{"@type":"RecurrenceRule","frequency":"daily"}]}
                """.utf8))

        #expect(event.calendarID == nil)
        #expect(event.seriesID == nil)
        #expect(event.isRecurring == nil)
        #expect(event.recurrenceRule == nil)
    }

    /// The server writes an event that has no calendar as an empty PHP array,
    /// which is `[]` on the wire and not `{}`. One such event must not fail
    /// the whole `CalendarEvent/get` it arrives in.
    @Test("a calendarIds that is an empty list decodes as no calendar")
    func emptyCalendarIDs() throws {
        let events = try JSONDecoder().decode(
            [CalendarEvent].self,
            from: Data(
                """
                [{"id":"1","calendarIds":[]},
                 {"id":"2","calendarIds":{}},
                 {"id":"3","calendarIds":{"9":false,"7":true}},
                 {"id":"4","calendarIds":{"8":true}}]
                """.utf8))

        #expect(events.map(\.calendarID) == [nil, nil, CalendarID("7"), CalendarID("8")])
    }

    @Test("an all-day event carries showWithoutTime and no zone at all")
    func allDayEvent() throws {
        let sommerfest = try #require(try events(from: "event-query-get").last)

        #expect(sommerfest.title == "Sommerfest")
        #expect(sommerfest.showWithoutTime == true)
        #expect(sommerfest.duration == "P1D")
        // Absent, not "UTC" and not the device's — an all-day event is
        // floating, and zoning it makes it move when the user travels.
        #expect(sommerfest.timeZone == nil)
        #expect(sommerfest.start == LocalDateTime(rawValue: "2026-08-08T00:00:00"))
    }

    /// A place is stored as a **label**, under a key the server chose and which
    /// nothing may read.
    @Test("a location decodes as one named label under an opaque key")
    func location() throws {
        let dentist = try events(from: "event-query-get")[1]

        #expect(dentist.locations?.count == 1)
        #expect(dentist.locationName == "Praxis Dr. Weber")
        #expect(dentist.locations?["1"]?.type == "Location")
        #expect(dentist.description == "Kontrolle")
        #expect(dentist.status == .confirmed)
        #expect(try events(from: "event-query-get")[2].status == .tentative)
    }

    // MARK: - CalendarEvent/query, expanded

    @Test("an expanded query answers one id per occurrence, in instance order")
    func expandedQuery() throws {
        let results = try results(from: "event-query-get-expanded")
        let query = try results.result(
            of: CallHandle<CalendarEventQuery>(callID: CallID(rawValue: "q0")))

        #expect(query.total == 5)
        #expect(
            query.ids == [
                CalendarEventID("10867_20260803T080000Z"),
                CalendarEventID("10867_20260805T080000Z"),
                CalendarEventID("10865"),
                CalendarEventID("10867_20260807T080000Z"),
                CalendarEventID("10866"),
            ])

        // A one-off keeps its plain series id even in an expanded answer: its
        // single occurrence *is* the event, and the plain id is the one
        // CalendarEvent/set accepts back.
        #expect(query.ids[2].rawValue.contains("_") == false)
    }

    /// The named guarantee: an occurrence's parent is read from the draft's
    /// `baseEventId` and **never** by splitting the id. The separator is
    /// plMail's own choice, the timestamp is the original start rather than the
    /// moved one, and a client that reassembled its own would be expanding
    /// recurrence rules by hand through the back door.
    @Test("an occurrence's parent is read from baseEventId, never parsed out of the id")
    func occurrenceParentComesFromSeriesID() throws {
        let list = try events(from: "event-query-get-expanded")
        let occurrences = list.filter(\.isOccurrence)

        #expect(occurrences.count == 3)

        for occurrence in occurrences {
            #expect(occurrence.seriesID == CalendarEventID("10867"))
            #expect(occurrence.writableID == CalendarEventID("10867"))
            // The id the query handed back is not the id a write goes to.
            #expect(occurrence.writableID != occurrence.id)
        }

        // A one-off is not an occurrence, and its writable id is its own.
        let oneOff = try #require(list.first { $0.id == CalendarEventID("10866") })

        #expect(oneOff.isOccurrence == false)
        #expect(oneOff.seriesID == nil)
        #expect(oneOff.writableID == oneOff.id)
    }

    /// A moved instance is drawn at its new time and still **named** by its
    /// old. File a `recurrenceOverrides` patch under `start` instead of
    /// `recurrenceId` and the server records an exception for an occurrence
    /// that was never there, leaving the real one still drawn.
    @Test("a moved occurrence's recurrenceId is its original start, not its actual one")
    func movedOccurrenceKeepsItsOriginalRecurrenceID() throws {
        let list = try events(from: "event-query-get-expanded")
        let moved = try #require(
            list.first { $0.id == CalendarEventID("10867_20260807T080000Z") })

        #expect(moved.title == "Standup (Retro-Woche)")
        #expect(moved.start == LocalDateTime(rawValue: "2026-08-07T11:00:00"))
        #expect(moved.recurrenceID == LocalDateTime(rawValue: "2026-08-07T10:00:00"))
        #expect(moved.start != moved.recurrenceID)

        // FORK (FORK.md 7): the zone the recurrenceId is read in is not
        // published in the draft's shape.
        #expect(moved.recurrenceIDTimeZone == nil)

        // An unmoved instance has the two agreeing, which is what makes the
        // moved case easy to miss without a test.
        let unmoved = try #require(
            list.first { $0.id == CalendarEventID("10867_20260803T080000Z") })

        #expect(unmoved.start == unmoved.recurrenceID)
    }

    /// The draft says an instance MUST NOT carry the series' rules. A client
    /// that read them off an occurrence would expand a series once per
    /// occurrence of it.
    @Test("an occurrence nulls the series' recurrence rules and overrides")
    func occurrenceNullsRecurrence() throws {
        let occurrence = try #require(
            try events(from: "event-query-get-expanded").first { $0.isOccurrence })

        #expect(occurrence.recurrenceRule == nil)
        #expect(occurrence.recurrenceOverrides == nil)
        // isRecurring is still true: it describes the series this came from.
        #expect(occurrence.isRecurring == true)
    }

    /// An expanded window past the account's `materialisedHorizon` is refused,
    /// because the expanded answer *is* the list of occurrences — a series that
    /// stops at the horizon would come back as a series that ends.
    @Test("an over-horizon expansion arrives as a typed cannotCalculateOccurrences")
    func cannotCalculateOccurrences() throws {
        let results = try results(from: "event-query-get-expanded")
        let handle = CallHandle<CalendarEventQuery>(callID: CallID(rawValue: "beyond"))
        let failure = try #require(results.failure(of: handle))

        guard case .methodFailed(let type, _, let callID) = failure else {
            Issue.record("Expected a method error, got \(failure)")
            return
        }

        #expect(type == .cannotCalculateOccurrences)
        #expect(type == .other("cannotCalculateOccurrences"))
        #expect(callID == CallID(rawValue: "beyond"))
        // Not a resync instruction and not a client bug — it is a window to
        // clamp, so neither flag may claim it.
        #expect(failure.requiresResync == false)
        #expect(failure.isRetryable == false)
    }

    // MARK: - recurrenceOverrides

    /// The map is keyed by each occurrence's **original** start and its values
    /// are arbitrary patches — decoded as raw JSON, because a fixed shape would
    /// silently drop whatever this version has not heard of, and the loss would
    /// only show when the map was written back, which replaces it whole.
    @Test("recurrenceOverrides decode keyed by LocalDateTime, values left as raw JSON")
    func recurrenceOverrides() throws {
        let results = try results(from: "event-overrides")
        let series = try #require(
            try results.result(of: CallHandle<CalendarEventGet>(callID: CallID(rawValue: "g1")))
                .list.first)

        let key = try #require(LocalDateTime(rawValue: "2026-08-07T10:00:00"))
        let override = try #require(series.recurrenceOverrides?[key])

        #expect(series.recurrenceOverrides?.count == 1)
        #expect(
            override
                == .object([
                    "title": .string("Standup (Retro-Woche)"),
                    "start": .string("2026-08-07T11:00:00"),
                ]))

        // The key is where the occurrence *was*; the start inside is where it
        // went. Confusing the two is how an exception lands on nothing.
        #expect(key.rawValue != override.objectValue?["start"]?.stringValue)
    }

    @Test("a successful update reports its key and a null value")
    func updateReportsNull() throws {
        let results = try results(from: "event-overrides")
        let set = try results.result(
            of: CallHandle<CalendarEventSet>(callID: CallID(rawValue: "ov")))

        #expect(set.oldState == CalendarEventSet.fixedState)
        #expect(set.newState == CalendarEventSet.fixedState)
        #expect(set.updated?[CalendarEventID("10867")] == JSONValue.null)
        #expect(set.hasFailures == false)
        // `{}` when empty, never `[]` — an array here would fail to decode
        // rather than quietly producing nothing.
        #expect(set.created?.isEmpty == true)
        #expect(set.notCreated?.isEmpty == true)
    }

    // MARK: - CalendarEvent/set results

    @Test("a create reports the id, the uid and the derived isRecurring")
    func createResult() throws {
        let results = try results(from: "event-set-create")
        let set = try results.result(
            of: CallHandle<CalendarEventSet>(callID: CallID(rawValue: "s0")))
        let created = try #require(set.created)

        #expect(created.count == 4)
        #expect(created["e1"]?.id == CalendarEventID("10865"))
        #expect(created["e1"]?.uid == "a2b69d2799e0d4e3bbcf91cf88f18bb1@plmail")
        #expect(created["e1"]?.calendarID == CalendarID("10542"))
        #expect(created["e1"]?.isRecurring == false)
        #expect(created["e1"]?.sequence == 0)

        // Derived server-side: a create carrying a rule the server cannot
        // convert comes back false, so this is the answer rather than an echo.
        #expect(created["e3"]?.isRecurring == true)
        #expect(created["e4"]?.calendarID == CalendarID("10543"))
        #expect(set.hasFailures == false)
    }

    /// §1.7's refusals, decoded into something a caller can act on: the type
    /// says what to do, and `properties` says which field to point at.
    @Test("a refused create names the properties it refused")
    func invalidPropertiesNamesOffenders() throws {
        let results = try results(from: "event-errors-update-destroy")
        let set = try results.result(
            of: CallHandle<CalendarEventSet>(callID: CallID(rawValue: "bad-props")))
        let error = try #require(set.notCreated?["bad"])

        #expect(set.hasFailures)
        #expect(error.type == .invalidProperties)
        #expect(error.invalidProperties == ["participants", "alerts"])
        #expect(error.isReadOnlyCalendar == false)
        #expect(set.firstFailure == error)
    }

    /// A `Z` on a start is refused rather than guessed at — "it says UTC, the
    /// zone beside it says Europe/Berlin, and guessing which the client meant
    /// moves a meeting by hours in silence".
    @Test("an instant sent as a start is refused, naming start")
    func invalidStartIsRefused() throws {
        let results = try results(from: "event-errors-update-destroy")
        let set = try results.result(
            of: CallHandle<CalendarEventSet>(callID: CallID(rawValue: "bad-start")))
        let error = try #require(set.notCreated?["badz"])

        #expect(error.type == .invalidProperties)
        #expect(error.invalidProperties == ["start"])
        #expect(error.description?.contains("LocalDateTime") == true)
    }

    /// **Not `notFound`.** This server minted the occurrence id, and a client
    /// told "no such event" would go looking for a bug in its own id handling
    /// rather than at `baseEventId`.
    @Test("an occurrence id in an update is refused by name, pointing at baseEventId")
    func occurrenceIDInUpdateIsRefusedByName() throws {
        let results = try results(from: "event-query-get-expanded")
        let set = try results.result(
            of: CallHandle<CalendarEventSet>(callID: CallID(rawValue: "instance-set")))
        let error = try #require(set.notUpdated?[CalendarEventID("10867_20260807T080000Z")])

        #expect(error.type == .invalidArguments)
        #expect(error.type != .notFound)
        #expect(error.description?.contains("baseEventId") == true)
        #expect(error.description?.contains("recurrenceOverrides") == true)
    }

    @Test("method-level refusals arrive as typed method errors")
    func methodLevelRefusals() throws {
        let results = try results(from: "event-errors-update-destroy")

        let cases: [(CallID, MethodErrorType)] = [
            (CallID(rawValue: "bad-window"), .invalidArguments),
            (CallID(rawValue: "bad-sort"), .unsupportedSort),
            (CallID(rawValue: "bad-account"), .accountNotSupportedByMethod),
        ]

        for (callID, expected) in cases {
            let failure = try #require(
                results.failure(of: CallHandle<CalendarEventQuery>(callID: callID)))

            guard case .methodFailed(let type, _, _) = failure else {
                Issue.record("Expected a method error for \(callID), got \(failure)")
                continue
            }

            #expect(type == expected)
        }
    }

    @Test("a destroy reports its ids, and a missing event is notFound rather than an error")
    func destroyAndNotFound() throws {
        let results = try results(from: "event-errors-update-destroy")
        let set = try results.result(
            of: CallHandle<CalendarEventSet>(callID: CallID(rawValue: "upd")))

        #expect(set.destroyed == [CalendarEventID("10868")])
        #expect(set.updated?[CalendarEventID("10865")] == JSONValue.null)
        #expect(set.hasFailures == false)

        let get = try results.result(
            of: CallHandle<CalendarEventGet>(callID: CallID(rawValue: "g-notfound")))

        // A foreign or missing event is notFound, never an error: "there is no
        // event 99999 for you" and "it is somebody else's" are one sentence.
        #expect(get.notFound == ["99999"])
        #expect(get.list.count == 1)
    }

    /// `CalendarEvent/get` returns `list` in repository order, and a query
    /// paired with a get renders in whatever `list` says.
    @Test("a get can be re-ordered back onto the ids the query asked for")
    func orderedByQueryIDs() throws {
        let results = try results(from: "event-query-get")
        let query = try results.result(
            of: CallHandle<CalendarEventQuery>(callID: CallID(rawValue: "q0")))
        let get = try results.result(
            of: CallHandle<CalendarEventGet>(callID: CallID(rawValue: "g0")))

        #expect(get.ordered(by: query.ids).map(\.id) == query.ids)
        // An id the get did not answer is dropped rather than crashing.
        #expect(get.ordered(by: [CalendarEventID("99999")]).isEmpty)
    }

    // MARK: - Helpers

    private func results(from fixture: String) throws -> MethodResults {
        try MethodResults.decode(body: Fixture.data(fixture), statusCode: 200)
    }

    private func calendars(from fixture: String) throws -> GetResult<JMAPCalendar> {
        try results(from: fixture).result(
            of: CallHandle<CalendarGet>(callID: CallID(rawValue: "c0")))
    }

    private func events(from fixture: String) throws -> [CalendarEvent] {
        try results(from: fixture).result(
            of: CallHandle<CalendarEventGet>(callID: CallID(rawValue: "g0"))
        ).list
    }
}
