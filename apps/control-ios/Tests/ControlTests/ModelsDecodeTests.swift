import XCTest
@testable import ControlKit

/// Decodificación de los modelos con fixtures JSON en los shapes del contrato
/// (`supabase/migrations/0005_read_rpcs.sql`; sin datos personales: demo).
final class ModelsDecodeTests: XCTestCase {
    func testInvitationAccepted() throws {
        XCTAssertEqual(try decodeFixture(InvitationAccepted.self, ContractFixtures.invitationAccepted),
                       InvitationAccepted(homeId: 2, membershipId: 40, memberId: 41, role: "member", kind: "guest"))
    }

    func testConfigResponse() throws {
        XCTAssertFalse(try decodeFixture(ConfigResponse.self, #"{"allow_registration":false}"#).allowRegistration)
        XCTAssertTrue(try decodeFixture(ConfigResponse.self, #"{"allow_registration":true}"#).allowRegistration)
        // Backends sin la clave: por defecto no se ofrece registro.
        XCTAssertFalse(try decodeFixture(ConfigResponse.self, "{}").allowRegistration)
    }

    func testUserResponseWithRefreshToken() throws {
        let user = try decodeFixture(UserResponse.self, """
        {"id":1,"name":"Demo","email":"demo@homita.example","token":"jwt-access",
         "refresh_token":"rt-1","created_at":"2026-11-08 09:30:00","updated_at":"2026-11-08 09:30:00"}
        """)
        XCTAssertEqual(user.id, 1)
        XCTAssertEqual(user.token, "jwt-access")
        XCTAssertEqual(user.refresh_token, "rt-1")
    }

    func testCalendarEntryWithFlags() throws {
        let calendar = try decodeFixture(CalendarEntry.self, """
        {"id":3,"name":"Familia","color":"#6923E2","token":"t","created_at":"2026-11-08 09:30:00",
         "updated_at":"2026-11-08 09:30:00","widget":0,"dashboard":1,"upcoming_event_count":3}
        """)
        XCTAssertFalse(calendar.showsInWidget)
        XCTAssertTrue(calendar.showsInDashboard)
        XCTAssertEqual(calendar.upcomingEventCount, 3)
    }

    func testCalendarDetailToleratesMissingFields() throws {
        let calendar = try decodeFixture(CalendarEntry.self, ##"{"id":3,"name":"Familia","color":"#6923E2"}"##)
        XCTAssertTrue(calendar.showsInWidget)
        XCTAssertEqual(calendar.upcomingEventCount, 0)
    }

    func testMemberEntry() throws {
        let member = try decodeFixture(MemberEntry.self, #"{"cu_id":10,"user_id":2,"name":"Demo","email":"demo@homita.example","role":"owner"}"#)
        XCTAssertEqual(member.role, "owner")
        XCTAssertEqual(member.user_id, 2)
        XCTAssertEqual(member.id, 10)
    }

    func testMemberEntryTluIdPayload() throws {
        // Regresión R1-01: `GET task-list/user` manda `tlu_id`, no `cu_id` (0005_read_rpcs.sql).
        let member = try decodeFixture(MemberEntry.self, #"{"tlu_id":11,"user_id":2,"name":"Demo","email":"demo@homita.example","role":"viewer"}"#)
        XCTAssertEqual(member.id, 11)
        XCTAssertNil(member.cu_id)
        // Si llegan ambas claves se prefiere `cu_id`.
        let both = try decodeFixture(MemberEntry.self, #"{"cu_id":10,"tlu_id":11,"user_id":2,"name":"Demo","email":"demo@homita.example","role":"owner"}"#)
        XCTAssertEqual(both.id, 10)
    }

    func testPersonEntryEditableBool() throws {
        let editable = try decodeFixture(PersonEntry.self, ##"{"id":1,"user_id":1,"name":"Ana","color":"#FF0000","editable":true}"##)
        XCTAssertTrue(editable.isEditable)
        let shared = try decodeFixture(PersonEntry.self, ##"{"id":2,"user_id":9,"name":"Bea","color":"#00FF00","editable":false}"##)
        XCTAssertFalse(shared.isEditable)
    }

    func testEventEntryWithPersonsAndAlarm() throws {
        let event = try decodeFixture(EventEntry.self, """
        {"id":5,"calendar_id":3,"title":"Reunión","date_at":"2026-11-08 09:30:00",
         "created_at":"2026-11-08 09:00:00","updated_at":"2026-11-08 09:00:00",
         "routine_id":null,"routine_date":null,"calendar_color":"#6923E2","calendar_name":"Familia",
         "alarm":10,"persons":[{"id":1,"user_id":1,"name":"Ana","color":"#FF0000"}]}
        """)
        XCTAssertEqual(event.alarm, 10)
        XCTAssertNil(event.routine_id)
        XCTAssertEqual(event.persons?.count, 1)
        XCTAssertNotNil(PHPDateTime.parse(event.date_at))
    }

    func testEventEntryEndDateWithAndWithout() throws {
        let with = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"Vacaciones","date_at":"2026-11-10 09:00:00","end_date":"2026-11-20","alarm":null}"#)
        XCTAssertEqual(with.end_date, "2026-11-20")
        let null = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"E","date_at":"2026-11-10 09:00:00","end_date":null,"alarm":null}"#)
        XCTAssertNil(null.end_date)
        // Backend anterior a 0030: la clave no existe.
        let absent = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"E","date_at":"2026-11-10 09:00:00","alarm":null}"#)
        XCTAssertNil(absent.end_date)
    }

    func testEventDetailMinimal() throws {
        let event = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"E","date_at":"2026-11-08 09:30:00","alarm":null}"#)
        XCTAssertNil(event.alarm)
    }

    func testRoutineEntryTolerantTypes() throws {
        let routine = try decodeFixture(RoutineEntry.self, """
        {"id":4,"calendar_id":3,"title":"Rutina","days":[1,5],"time":"09:00","start_date":"2026-11-02",
         "end_date":null,"active":1,"available_from":"2026-11-02 00:00:00","frequency":"weekly",
         "interval":"2","created_at":"2026-11-02 00:00:00","updated_at":"2026-11-02 00:00:00",
         "calendar_name":"Familia","calendar_color":"#6923E2","alarm":null,
         "persons":[{"id":1,"user_id":1,"name":"Ana","color":"#FF0000"}]}
        """)
        XCTAssertTrue(routine.isActive)
        XCTAssertEqual(routine.weekdays, [1, 5])
        XCTAssertEqual(routine.intervalValue, 2) // "2" string tolerado (FlexInt)
        XCTAssertEqual(routine.frequency, "weekly")
    }

    func testTaskListEntryFlags() throws {
        let list = try decodeFixture(TaskListEntry.self, """
        {"id":2,"name":"Compra","color":"#6923E2","token":"t","sort":"custom",
         "created_at":"2026-11-08 09:30:00","updated_at":"2026-11-08 09:30:00",
         "widget":0,"dashboard":1,"pending_task_count":4}
        """)
        XCTAssertFalse(list.showsInWidget)
        XCTAssertEqual(list.pendingTaskCount, 4)
        XCTAssertEqual(list.sort, "custom")
    }

    func testTaskListEntryPosition() throws {
        let with = try decodeFixture(TaskListEntry.self, ##"{"id":2,"name":"Compra","color":"#6923E2","sort":"custom","position":3}"##)
        XCTAssertEqual(with.positionValue, 3)
        let asString = try decodeFixture(TaskListEntry.self, ##"{"id":2,"name":"Compra","color":"#6923E2","sort":"custom","position":"2"}"##)
        XCTAssertEqual(asString.positionValue, 2) // FlexInt tolera string numérico
        let null = try decodeFixture(TaskListEntry.self, ##"{"id":2,"name":"Compra","color":"#6923E2","sort":"custom","position":null}"##)
        XCTAssertNil(null.positionValue)
        let without = try decodeFixture(TaskListEntry.self, ##"{"id":2,"name":"Compra","color":"#6923E2","sort":"custom"}"##)
        XCTAssertNil(without.positionValue)
    }

    func testTaskEntryCompletedStates() throws {
        let pending = try decodeFixture(TaskEntry.self, #"{"id":7,"task_list_id":2,"title":"Leche","completed_at":null,"order":1}"#)
        XCTAssertFalse(pending.isCompleted)
        XCTAssertEqual(pending.orderValue, 1)
        let done = try decodeFixture(TaskEntry.self, #"{"id":8,"task_list_id":2,"title":"Pan","completed_at":"2026-11-08 09:30:00","order":"2"}"#)
        XCTAssertTrue(done.isCompleted)
        XCTAssertEqual(done.orderValue, 2) // "2" string tolerado (FlexInt)
    }

    func testOkResponseShapes() throws {
        XCTAssertTrue(try decodeFixture(OkResponse.self, #"{"success":true}"#).success?.value == true)
        XCTAssertEqual(try decodeFixture(OkResponse.self, #"{"status":"ok"}"#).status, "ok")
    }

    func testInvitationFixturesDecode() throws {
        let list = try decodeFixture([InvitationItem].self, ContractFixtures.invitationList)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].memberId, 3)
        XCTAssertEqual(list[0].memberName, "Luz")
        XCTAssertNil(list[1].memberId)
        let created = try decodeFixture(InvitationCreated.self, ContractFixtures.invitationCreated)
        XCTAssertEqual(created.code.count, 32)
        XCTAssertEqual(created.item.kind, "guest")
        XCTAssertEqual(try decodeFixture(InvitationItem.self, ContractFixtures.invitationRevoked).status, "revoked")
    }

    func testInvitationCreatedRedactsCode() throws {
        let created = try decodeFixture(InvitationCreated.self, ContractFixtures.invitationCreated)
        for text in [created.description, created.debugDescription, "\(created)", String(reflecting: created)] {
            XCTAssertFalse(text.contains(ContractFixtures.invitationCode), text)
        }
    }

    // MARK: - 0056: tipos de calendario y series

    func testCalendarEntryWithTypeAndDefaults() throws {
        let calendar = try decodeFixture(CalendarEntry.self, """
        {"id":3,"name":"Cumpleaños","color":"#EC4899","token":"t","created_at":"2026-11-08 09:30:00",
         "updated_at":"2026-11-08 09:30:00","widget":1,"dashboard":1,"upcoming_event_count":0,
         "home_id":2,"type":"birthday","defaults":{"recurrence":"yearly","all_day":true,"alarm":0,
         "title_template":"Cumpleaños de {name}"}}
        """)
        XCTAssertEqual(calendar.home_id, 2)
        XCTAssertEqual(calendar.type, "birthday")
        XCTAssertEqual(calendar.defaults?.recurrence, "yearly")
        XCTAssertEqual(calendar.defaults?.alarm, .minutes(0))
    }

    func testCalendarEntryWithoutNewKeys() throws {
        let calendar = try decodeFixture(CalendarEntry.self, ##"{"id":3,"name":"Familia","color":"#6923E2"}"##)
        XCTAssertNil(calendar.home_id)
        XCTAssertNil(calendar.type)
        XCTAssertNil(calendar.defaults)
    }

    func testCalendarDefaultsAlarmTriState() throws {
        XCTAssertEqual(try decodeFixture(CalendarDefaults.self, #"{}"#).alarm, .absent)
        XCTAssertEqual(try decodeFixture(CalendarDefaults.self, #"{"alarm":null}"#).alarm, .off)
        XCTAssertEqual(try decodeFixture(CalendarDefaults.self, #"{"alarm":0}"#).alarm, .minutes(0))
    }

    func testCalendarDefaultsPreservesUnknownKeys() throws {
        let defaults = try decodeFixture(CalendarDefaults.self, #"{"alarm":10,"foo":1,"title_template":"Cumple {name}"}"#)
        XCTAssertEqual(defaults.alarm, .minutes(10))
        XCTAssertEqual(defaults.titleTemplate, "Cumple {name}")
        XCTAssertEqual(defaults.extra["foo"], .number(1))
    }

    func testCalendarTypeFieldsUnknownType() throws {
        let type = try decodeFixture(CalendarTypeEntry.self, """
        {"code":"custom","name":"Personalizado","icon":"star","color":"#000000",
         "defaults":{},"fields":[{"key":"name","type":"text","required":true,"max":100},
         {"key":"weird","type":"futuro","required":false}],"sort":3}
        """)
        XCTAssertEqual(type.code, "custom")
        XCTAssertEqual(type.fields?.count, 2)
        XCTAssertEqual(type.fields?[0].type, .text)
        XCTAssertEqual(type.fields?[1].type, .unknown("futuro"))
    }

    /// Catálogo completo de 0058 (general y birthday de 0056 + los 6 tipos nuevos): `number`,
    /// `kind`, `label` y el marcador `end_date` con `end_required` true/false y sin `required`.
    func testCalendarTypeCatalogDecode() throws {
        let types = try decodeFixture([CalendarTypeEntry].self, """
        [
        {"code":"general","name":"General","icon":"calendar","color":"#6923E2","defaults":{},"fields":[],"sort":1},
        {"code":"birthday","name":"Cumpleaños","icon":"gift","color":"#EC4899",
         "defaults":{"recurrence":"yearly","all_day":true,"alarm":0,"title_template":"Cumpleaños de {name}"},
         "fields":[{"key":"name","type":"text","required":true,"max":100},
                   {"key":"person_id","type":"person","required":false},
                   {"key":"year","type":"year","required":false}],"sort":2},
        {"code":"anniversary","name":"Aniversarios","icon":"heart","color":"#E5527A",
         "defaults":{"recurrence":"yearly","all_day":true,"alarm":1440,"title_template":"Aniversario: {what}"},
         "fields":[{"key":"what","type":"text","required":true,"max":100,"label":"Qué"},
                   {"key":"year","type":"year","required":false,"label":"Año de inicio"}],"sort":3},
        {"code":"health","name":"Salud","icon":"cross.case","color":"#2E9E8F",
         "defaults":{"recurrence":null,"all_day":false,"alarm":60,"title_template":"{specialty} · {patient.name}"},
         "fields":[{"key":"patient","type":"person","required":true,"label":"Paciente"},
                   {"key":"place","type":"text","required":false,"max":100,"label":"Lugar"},
                   {"key":"specialty","type":"text","required":false,"max":100,"label":"Especialidad"}],"sort":4},
        {"code":"school","name":"Colegio","icon":"graduationcap","color":"#4C7BD9",
         "defaults":{"recurrence":null,"all_day":true,"alarm":780},
         "fields":[{"key":"child","type":"person","required":true,"label":"Niño/a"},
                   {"key":"end_date","type":"end_date","end_required":false}],"sort":5},
        {"code":"vacation","name":"Vacaciones y viajes","icon":"airplane","color":"#F2994A",
         "defaults":{"recurrence":null,"all_day":true,"alarm":10080,"title_template":"{destination}"},
         "fields":[{"key":"destination","type":"text","required":true,"max":100,"label":"Destino"},
                   {"key":"who","type":"text","required":false,"max":100,"label":"Quiénes van"},
                   {"key":"cost","type":"number","required":false,"label":"Coste"},
                   {"key":"end_date","type":"end_date","end_required":true}],"sort":6},
        {"code":"bills","name":"Pagos y vencimientos","icon":"creditcard","color":"#8E6BD1",
         "defaults":{"recurrence":"yearly","all_day":true,"alarm":10080,"title_template":"Vence: {what}"},
         "fields":[{"key":"what","type":"text","required":true,"max":100,"label":"Qué vence"},
                   {"key":"amount","type":"number","required":false,"label":"Importe"},
                   {"key":"owner","type":"person","required":false,"label":"Quién se encarga"}],"sort":7},
        {"code":"pet","name":"Mascota","icon":"pawprint","color":"#A9743F",
         "defaults":{"recurrence":"yearly","all_day":true,"alarm":1440,"title_template":"{what} · {pet.name}"},
         "fields":[{"key":"what","type":"text","required":true,"max":100,"label":"Qué"},
                   {"key":"pet","type":"person","required":true,"kind":"pet","label":"Mascota"}],"sort":8}
        ]
        """)
        XCTAssertEqual(types.map(\.code),
                       ["general", "birthday", "anniversary", "health", "school", "vacation", "bills", "pet"])
        // defaults: null (recurrence de salud/vacaciones) e importes no estándar (780 colegio)
        XCTAssertNil(types.first(where: { $0.code == "health" })?.defaults?.recurrence)
        XCTAssertEqual(types.first(where: { $0.code == "health" })?.defaults?.alarm, .minutes(60))
        XCTAssertEqual(types.first(where: { $0.code == "school" })?.defaults?.alarm, .minutes(780))
        XCTAssertEqual(types.first(where: { $0.code == "vacation" })?.defaults?.titleTemplate, "{destination}")
        // fields: number, kind y label
        let vacation = types.first(where: { $0.code == "vacation" })!.fields!
        XCTAssertEqual(vacation.first(where: { $0.key == "cost" })?.type, .number)
        XCTAssertEqual(vacation.first(where: { $0.key == "destination" })?.label, "Destino")
        let petField = types.first(where: { $0.code == "pet" })!.fields!.first(where: { $0.key == "pet" })
        XCTAssertEqual(petField?.kind, "pet")
        XCTAssertEqual(petField?.label, "Mascota")
        // marcador end_date: endRequired true/false y sin required
        let schoolMarker = types.first(where: { $0.code == "school" })!.fields!.last
        XCTAssertEqual(schoolMarker?.type, .endDate)
        XCTAssertEqual(schoolMarker?.endRequired, false)
        XCTAssertNil(schoolMarker?.required)
        let vacationMarker = vacation.last
        XCTAssertEqual(vacationMarker?.type, .endDate)
        XCTAssertEqual(vacationMarker?.endRequired, true)
        XCTAssertNil(vacationMarker?.required)
    }

    func testEventEntryWithSeriesKeys() throws {
        let event = try decodeFixture(EventEntry.self, """
        {"id":5,"calendar_id":3,"title":"Cumpleaños de Ana","date_at":"2026-03-14 00:00:00",
         "alarm":0,"all_day":true,"recurrence":"yearly","recurrence_until":null,
         "occurrence_date":"2026-03-14","years":36,"notes":"tarta",
         "details":{"name":"Ana","year":1990},"alarm_source":"type"}
        """)
        XCTAssertEqual(event.all_day?.value, true)
        XCTAssertEqual(event.recurrence, "yearly")
        XCTAssertEqual(event.occurrence_date, "2026-03-14")
        XCTAssertEqual(event.years?.value, 36)
        XCTAssertEqual(event.notes, "tarta")
        XCTAssertEqual(event.details?.name, "Ana")
        XCTAssertEqual(event.details?.year, 1990)
        XCTAssertEqual(event.alarm_source, "type")
        XCTAssertTrue(event.isAllDay)
        XCTAssertTrue(event.isSeries)
    }

    func testEventEntryWithoutNewKeysTolerated() throws {
        let event = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"E","date_at":"2026-11-10 09:00:00","alarm":null}"#)
        XCTAssertNil(event.all_day)
        XCTAssertNil(event.recurrence)
        XCTAssertNil(event.occurrence_date)
        XCTAssertNil(event.details)
        XCTAssertFalse(event.isAllDay)
        XCTAssertFalse(event.isSeries)
    }

    func testRowKeyDistinctPerOccurrence() throws {
        let first = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"Cumple","date_at":"2026-03-14 00:00:00","occurrence_date":"2026-03-14"}"#)
        let second = try decodeFixture(EventEntry.self, #"{"id":5,"calendar_id":3,"title":"Cumple","date_at":"2027-03-14 00:00:00","occurrence_date":"2027-03-14"}"#)
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.rowKey, second.rowKey)
        XCTAssertEqual(first.rowKey, "5#2026-03-14")
        XCTAssertEqual(second.rowKey, "5#2027-03-14")
    }
}
