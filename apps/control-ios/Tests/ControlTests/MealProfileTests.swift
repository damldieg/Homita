import XCTest
@testable import ControlKit

final class MealProfileTests: XCTestCase {
    private let profileJSON = """
    {"home_id":7,"timezone":"Europe/Madrid","can_edit":true,
     "profile":{"week_start_day":1,"shopping_day":6,"cook_minutes_weekday":null,"cook_minutes_weekend":60,
       "cook_skill":null,"equipment":["stove","oven","microwave"],"freezer_space":null,"repeat_policy":null,
       "leftovers":null,"dessert":null,"budget_weekly":120.5,"task_list_id":null,"group_by_section":true,
       "preferences":{"x":1},"schema_version":1},
     "slots":[{"slot":"lunch","enabled":true,"time":"14:00"},{"slot":"dinner","enabled":true,"time":"21:00"}],
     "members":[{"home_member_id":3,"name":"Ana","kind":"adult","color":"#112233","linked":true,"is_me":true,
       "age_band":"adult","portion_size":null,"allergies_answered":true,
       "allergies":[{"allergen":"egg","severity":"no_traces"}],"diet":"omnivore","diet_note":null,"goals":[],
       "dislikes":["coliflor"],"favorites":[],"quirks":null,"spice":1,"preferences":{}}],
     "candidates":[{"id":3,"home_id":7,"kind":"adult","name":"Ana","color":"#112233","status":"active","linked":true},
       {"id":5,"home_id":7,"kind":"child","name":"Leo","color":null,"status":"active","linked":false}],
     "schedule":[{"home_member_id":3,"weekday":2,"slot":"lunch","status":"out"}]}
    """

    func testDecodeProfile() async throws {
        StubURLProtocol.reset { _ in StubURLProtocol.Stub(json: self.profileJSON) }
        let profile = try await MealRepository(client: makeTestClient()).profile()
        let sent = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(sent.httpMethod, "GET")
        XCTAssertTrue(sent.url?.path.hasSuffix("/api/meal/profile") == true)
        XCTAssertEqual(profile.homeId, 7)
        XCTAssertEqual(profile.profile.budgetWeekly, 120.5)
        XCTAssertEqual(profile.profile.cookMinutesWeekend, 60)
        XCTAssertEqual(profile.slots.map(\.time), ["14:00", "21:00"])
        XCTAssertEqual(profile.members[0].allergies, [MealAllergy(allergen: "egg", severity: "no_traces")])
        XCTAssertTrue(profile.members[0].isMe)
        XCTAssertEqual(profile.schedule[0].status, "out")
        XCTAssertEqual(profile.candidates.map(\.id), [3, 5])
        XCTAssertEqual(profile.candidates[1].kind, "child")
    }

    /// R1-01: la pantalla carga A1 solo de `GET meal/profile`; `GET home/member` (403 sin `home.view`) no se llama.
    func testStoreLoadsCandidatesWithoutHomeMemberCall() async throws {
        StubURLProtocol.reset { req in
            if req.url?.path.contains("/home/member") == true {
                return StubURLProtocol.Stub(status: 403, json: #"{"error":"Not Allowed"}"#)
            }
            return StubURLProtocol.Stub(json: self.profileJSON)
        }
        let store = MealProfileStore(meals: MealRepository(client: makeTestClient()), activeHomeId: { "7" })
        await store.load()
        XCTAssertEqual(store.state, .loaded)
        XCTAssertEqual(store.candidates.map(\.id), [3, 5])
        XCTAssertEqual(store.profile?.members.map(\.homeMemberId), [3])
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.url?.path.contains("/home/member") == true })
    }

    /// Sin `menu.view` el servidor responde 403: mensaje claro en vez del genérico.
    func testStoreShowsClearMessageOn403() async throws {
        StubURLProtocol.reset { _ in StubURLProtocol.Stub(status: 403, json: #"{"error":"Not Allowed"}"#) }
        let store = MealProfileStore(meals: MealRepository(client: makeTestClient()), activeHomeId: { "7" })
        await store.load()
        XCTAssertEqual(store.state, .failed("No tienes permiso para ver el menú de este hogar. Pídele acceso a un administrador."))
    }

    func testMealRequestsShapeAndHeader() async throws {
        StubURLProtocol.reset { _ in StubURLProtocol.Stub(json: #"{"success":true}"#) }
        let client = APIClient(baseURL: URL(string: "https://test.supabase.co/functions/v1/api")!,
                               session: StubURLProtocol.session(), tokenProvider: { "tok" }, homeIdProvider: { "7" },
                               readCache: ReadCache(directory: FileManager.default.temporaryDirectory
                                   .appendingPathComponent("readcache-\(UUID().uuidString)")))
        let repo = MealRepository(client: client)
        try await repo.updateHome(MealHomeUpdate(shoppingDay: 5))
        try await repo.updateMember(MealMemberUpdate(homeMemberId: 3, diet: "vegan", spice: 2))
        try await repo.setSlots([MealSlot(slot: "lunch", enabled: true, time: "14:30")])
        try await repo.setSchedule([MealScheduleEntry(homeMemberId: 3, weekday: 1, slot: "lunch", status: "out")])
        let sent = StubURLProtocol.requests
        XCTAssertEqual(sent.map { $0.httpMethod ?? "" }, ["PATCH", "PATCH", "PUT", "PUT"])
        XCTAssertEqual(sent.map { $0.value(forHTTPHeaderField: "X-Home-Id") ?? "" }, ["7", "7", "7", "7"])
        func body(_ i: Int) throws -> String { String(data: try XCTUnwrap(sent[i].capturedBody), encoding: .utf8) ?? "" }
        XCTAssertEqual(try body(0), #"{"shopping_day":5}"#)
        XCTAssertEqual(try body(1), #"{"diet":"vegan","home_member_id":3,"spice":2}"#)
        XCTAssertEqual(try body(2), #"{"slots":[{"enabled":true,"slot":"lunch","time":"14:30"}]}"#)
        XCTAssertEqual(try body(3), #"{"entries":[{"home_member_id":3,"slot":"lunch","status":"out","weekday":1}]}"#)
        XCTAssertTrue(sent[2].url?.path.hasSuffix("/api/meal/slots") == true)
    }

    func testRemoveMemberBody() throws {
        let data = try JSONCoding.encoder().encode(MealMemberUpdate(homeMemberId: 4, eats: false))
        XCTAssertEqual(String(data: data, encoding: .utf8), #"{"eats":false,"home_member_id":4}"#)
    }

    func testTasteBlockDetection() {
        XCTAssertTrue(MealMemberUpdate(homeMemberId: 1, dislikes: ["a"], spice: 1).onlyTasteBlock)
        XCTAssertFalse(MealMemberUpdate(homeMemberId: 1, diet: "vegan", spice: 1).onlyTasteBlock)
        XCTAssertFalse(MealMemberUpdate(homeMemberId: 1, ageBand: "adult").onlyTasteBlock)
    }

    func testEaterCandidatesExcludePetsAndInactive() {
        let members = [
            HomeMember(id: 1, homeId: 7, kind: "adult", name: "A"),
            HomeMember(id: 2, homeId: 7, kind: "pet", name: "Rex"),
            HomeMember(id: 3, homeId: 7, kind: "child", name: "N", status: "inactive"),
            HomeMember(id: 4, homeId: 7, kind: "guest", name: "G"),
        ]
        XCTAssertEqual(MealRules.eaterCandidates(members).map(\.id), [1, 4])
    }

    func testDefaultAgeBandAndTimes() {
        XCTAssertEqual(MealRules.defaultAgeBand(kind: "child"), "4-12")
        XCTAssertEqual(MealRules.defaultAgeBand(kind: "adult"), "adult")
        XCTAssertEqual(MealRules.minutes(fromTime: "14:05"), 845)
        XCTAssertNil(MealRules.minutes(fromTime: "25:00"))
        XCTAssertEqual(MealRules.time(fromMinutes: 845), "14:05")
    }

    func testStartCompleteNeedsAllergyAnswerForEveryone() throws {
        var profile = try JSONCoding.decoder().decode(MealProfile.self, from: Data(profileJSON.utf8))
        XCTAssertTrue(MealRules.startComplete(profile))
        profile.members[0].allergiesAnswered = false
        XCTAssertFalse(MealRules.startComplete(profile))
        profile.members = []
        XCTAssertFalse(MealRules.startComplete(profile))
    }

    private func out(_ day: Int, _ slot: String) -> MealScheduleEntry {
        MealScheduleEntry(homeMemberId: 3, weekday: day, slot: slot, status: "out")
    }
    private func home(_ day: Int, _ slot: String) -> MealScheduleEntry {
        MealScheduleEntry(homeMemberId: 3, weekday: day, slot: slot, status: "home")
    }

    func testOutScheduleModes() throws {
        let profile = try JSONCoding.decoder().decode(MealProfile.self, from: Data(profileJSON.utf8))
        func run(_ modes: [Int: OutMode], _ current: [MealScheduleEntry]) -> [MealScheduleEntry] {
            MealRules.outSchedule(modes: modes, eaters: [3], slots: profile.slots, current: current)
        }
        // (a) día completo
        XCTAssertEqual(run([3: .full], []), [out(3, "lunch"), out(3, "dinner")])
        // (b) solo comida: la cena que estaba fuera vuelve a casa
        XCTAssertEqual(run([3: .lunch], [out(3, "lunch"), out(3, "dinner")]), [home(3, "dinner")])
        XCTAssertEqual(run([3: .lunch], []), [out(3, "lunch")])
        // (c) solo cena
        XCTAssertEqual(run([3: .dinner], [out(3, "lunch"), out(3, "dinner")]), [home(3, "lunch")])
        XCTAssertEqual(run([3: .dinner], []), [out(3, "dinner")])
        // (d) ninguno: todo lo que estaba fuera vuelve a casa
        XCTAssertEqual(run([:], [out(3, "lunch"), out(3, "dinner")]), [home(3, "lunch"), home(3, "dinner")])
        // desayuno, media mañana y merienda nunca salen como out; día completo solo emite comida y cena
        let all = ["breakfast", "midmorning", "lunch", "snack", "dinner"].map {
            MealSlot(slot: $0, enabled: true, time: "10:00")
        }
        let full = MealRules.outSchedule(modes: [3: .full], eaters: [3], slots: all, current: [])
        XCTAssertEqual(full, [out(3, "lunch"), out(3, "dinner")])
        XCTAssertTrue(MealRules.outSchedule(modes: [3: .lunch, 4: .dinner, 5: .full], eaters: [3], slots: all, current: [])
            .allSatisfy { ["lunch", "dinner"].contains($0.slot) })
        // una fila antigua con desayuno fuera no se toca
        XCTAssertEqual(run([3: .none], [out(3, "breakfast")]), [])
        // (e) sin cambios
        XCTAssertEqual(run([3: .full], [out(3, "lunch"), out(3, "dinner")]), [])
        XCTAssertEqual(run([:], []), [])
    }

    func testOutModesReadsSchedule() throws {
        var profile = try JSONCoding.decoder().decode(MealProfile.self, from: Data(profileJSON.utf8))
        profile.schedule = [
            out(1, "lunch"), out(1, "dinner"), out(2, "lunch"), out(3, "dinner"),
            MealScheduleEntry(homeMemberId: 3, weekday: 4, slot: "breakfast", status: "out"),
        ]
        // desayuno fuera (día 4) se ignora → ninguno
        XCTAssertEqual(MealRules.outModes(profile), [1: .full, 2: .lunch, 3: .dinner])
        XCTAssertNil(MealRules.outModes(profile)[4])
        // día mixto: otro comensal sin `out` → ninguno
        var two = profile
        two.members.append(two.members[0])
        two.members[1].homeMemberId = 9
        XCTAssertEqual(MealRules.outModes(two), [:])
        // franja inactiva: con solo la cena activa, cena fuera = día completo
        profile.slots[0].enabled = false
        XCTAssertEqual(MealRules.outModes(profile)[1], .full)
        XCTAssertEqual(MealRules.outModes(profile)[3], .full)
        XCTAssertNil(MealRules.outModes(profile)[2])
    }

    func testMealGetIsNotCached() {
        XCTAssertFalse(ReadCache.isCacheable(APIRequest(method: .get, path: "meal/profile")))
    }

    // MARK: - Países del hogar (0046)

    func testDecodeCountriesPresentAndAbsent() async throws {
        let withCountries = profileJSON.replacingOccurrences(of: #""group_by_section":true,"#,
                                                             with: #""group_by_section":true,"countries":["AR","ES"],"#)
        StubURLProtocol.reset { _ in StubURLProtocol.Stub(json: withCountries) }
        var loaded = try await MealRepository(client: makeTestClient()).profile()
        XCTAssertEqual(loaded.profile.countries, ["AR", "ES"])
        // servidor anterior a 0046: sin la clave → lista vacía
        StubURLProtocol.reset { _ in StubURLProtocol.Stub(json: self.profileJSON) }
        loaded = try await MealRepository(client: makeTestClient()).profile()
        XCTAssertEqual(loaded.profile.countries, [])
    }

    func testSetCountriesSendsFullListAndReloads() async throws {
        let withCountries = profileJSON.replacingOccurrences(of: #""group_by_section":true,"#,
                                                             with: #""group_by_section":true,"countries":["AR","ES"],"#)
        StubURLProtocol.reset { req in
            req.httpMethod == "PATCH" ? StubURLProtocol.Stub(json: #"{"success":true}"#) : StubURLProtocol.Stub(json: withCountries)
        }
        let store = MealProfileStore(meals: MealRepository(client: makeTestClient()), activeHomeId: { "7" })
        await store.setCountries(["AR", "ES", "AR"])
        let patch = try XCTUnwrap(StubURLProtocol.requests.first { $0.httpMethod == "PATCH" })
        XCTAssertTrue(patch.url?.path.hasSuffix("/api/meal/profile") == true)
        XCTAssertEqual(String(data: try XCTUnwrap(patch.capturedBody), encoding: .utf8), #"{"countries":["AR","ES"]}"#)
        XCTAssertEqual(store.profile?.profile.countries, ["AR", "ES"])
        XCTAssertNil(store.errorMessage)
        await store.setCountries([])
        let last = try XCTUnwrap(StubURLProtocol.requests.last { $0.httpMethod == "PATCH" })
        XCTAssertEqual(String(data: try XCTUnwrap(last.capturedBody), encoding: .utf8), #"{"countries":[]}"#)
    }

    func testCountryListMatchesServerAndHasSpanishNames() {
        XCTAssertEqual(MealCountries.codes.count, 51)
        XCTAssertEqual(Set(MealCountries.codes).count, 51)
        XCTAssertTrue(MealCountries.codes.allSatisfy { $0.count == 2 && $0 == $0.uppercased() })
        XCTAssertEqual(MealCountries.name("ES"), "España")
        XCTAssertEqual(MealCountries.name("AR"), "Argentina")
        XCTAssertEqual(MealCountries.flag("AR"), "\u{1F1E6}\u{1F1F7}")
        XCTAssertEqual(MealCountries.flag("xx9"), "")
        XCTAssertEqual(MealCountries.sorted.count, 51)
        XCTAssertEqual(MealCountries.sorted.first.map(MealCountries.name), "Alemania")
    }

    /// El campo del presupuesto guarda al salir del campo: acepta coma decimal, redondea a céntimos y rechaza lo inválido.
    func testMealBudgetParseAndFormat() {
        XCTAssertEqual(MealBudget.parse("120"), 120)
        XCTAssertEqual(MealBudget.parse(" 85,5 "), 85.5)
        XCTAssertEqual(MealBudget.parse("99.999"), 100)
        XCTAssertEqual(MealBudget.parse("0"), 0)
        XCTAssertNil(MealBudget.parse(""))
        XCTAssertNil(MealBudget.parse("-3"))
        XCTAssertNil(MealBudget.parse("abc"))
        XCTAssertNil(MealBudget.parse("1000000"))
        XCTAssertEqual(MealBudget.format(nil), "")
        XCTAssertEqual(MealBudget.format(85.5), "85.5")
        XCTAssertEqual(MealBudget.format(120), "120")
    }
}
