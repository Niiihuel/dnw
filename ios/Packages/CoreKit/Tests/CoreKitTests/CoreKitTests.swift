import Foundation
import Testing

@testable import CoreKit

@Suite struct CodeTests {
    @Test func readsWhatPeopleType() throws {
        let code = try #require(Code(.invitation, typed: " k7p4-mx2q\n"))
        #expect(code.symbols == "K7P4MX2Q")
        #expect(code.groups == ["K7P4", "MX2Q"])
        #expect(Code(.invitation, typed: "O0oI-1lLi")?.symbols == "00011111")
        #expect(Code(.invitation, typed: "K7P4MX2") == nil)
        #expect(Code(.invitation, typed: "K7P4MX2QQ") == nil)
        #expect(Code(.invitation, typed: "K7P4MX2U") == nil)
    }

    @Test func newCodesAreDifferentAndReadable() {
        let codes = Set((0..<200).map { _ in Code(.recovery) })
        #expect(codes.count == 200)
        #expect(codes.allSatisfy { Code(.recovery, typed: $0.groups.joined(separator: " ")) == $0 && $0.groups.count == 6 })
    }

    @Test func onlyTheSameCodeUnwrapsTheKey() async throws {
        let key = SpaceKey()
        let code = Code(.invitation)
        let wrapped = try await code.secrets().wrap(key)
        #expect(try await Code(.invitation, typed: code.symbols)!.secrets().unwrap(wrapped) == key)
        #expect(await code.secrets().proof.count == 32)
        let other = await Code(.invitation).secrets()
        #expect(throws: (any Error).self) { try other.unwrap(wrapped) }
    }

    /// Los de RFC 7914, sección 11: la derivación da lo mismo en iOS y en Linux.
    @Test func matchesThePublishedVectors() {
        let one = stretch("passwd", salt: "salt", rounds: 1).withUnsafeBytes { Data($0) }
        #expect(one.hex == "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
        let many = stretch("Password", salt: "NaCl", rounds: 80_000).withUnsafeBytes { Data($0) }
        #expect(many.hex == "4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56")
    }
}

@Suite struct SpaceKeyTests {
    @Test func whatIsSealedOpensOnlyAsWhatItIs() throws {
        let key = SpaceKey()
        let (one, two) = (UUID(), UUID())
        let sealed = try key.seal(Data("hola".utf8), as: .preview(one))
        #expect(try key.open(sealed, as: .preview(one)) == Data("hola".utf8))
        #expect(!sealed.contains(Data("hola".utf8)))
        #expect(throws: (any Error).self) { try key.open(sealed, as: .preview(two)) }
        #expect(throws: (any Error).self) { try key.open(sealed, as: .document(one)) }
        #expect(throws: (any Error).self) { try SpaceKey().open(sealed, as: .preview(one)) }
        var touched = sealed
        touched[touched.count / 2] ^= 1
        #expect(throws: (any Error).self) { try key.open(touched, as: .preview(one)) }
        #expect(throws: (any Error).self) { try key.open(Data("corto".utf8), as: .preview(one)) }
        #expect(try key.seal(Data("hola".utf8), as: .preview(one)) != sealed)
    }
}

@Suite struct DayTests {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    @Test func countsDaysTogether() {
        let start = Day(year: 2024, month: 3, day: 15)
        #expect(start.days(to: start) == 0)
        #expect(start.days(to: Day(year: 2024, month: 3, day: 16)) == 1)
        #expect(start.days(to: Day(year: 2025, month: 3, day: 15)) == 365)
        #expect(Day(year: 2024, month: 2, day: 28).days(to: Day(year: 2024, month: 3, day: 1)) == 2)
    }

    @Test func theDayIsTheOneOfEachPlace() {
        let moment = Date(milliseconds: 1_798_081_200_000)  // 2026-12-24, 03:00 UTC
        #expect(Day(moment, in: calendar("America/Sao_Paulo")) == Day(year: 2026, month: 12, day: 24))
        #expect(Day(moment, in: calendar("America/Los_Angeles")) == Day(year: 2026, month: 12, day: 23))
        for zone in ["Pacific/Kiritimati", "America/Santiago", "Asia/Tokyo"] {
            let day = Day(year: 2026, month: 9, day: 6)  // En Santiago, ese día la medianoche no existe.
            #expect(Day(day.date(in: calendar(zone)), in: calendar(zone)) == day)
        }
    }

    @Test func countsToTheNextBirthday() {
        let birthday = Day(year: 1999, month: 3, day: 1)
        #expect(birthday.daysToAnniversary(from: Day(year: 2026, month: 3, day: 1)) == 0)
        #expect(birthday.daysToAnniversary(from: Day(year: 2026, month: 2, day: 27)) == 2)
        #expect(birthday.daysToAnniversary(from: Day(year: 2026, month: 3, day: 2)) == 364)
        #expect(Day(year: 2000, month: 2, day: 29).daysToAnniversary(from: Day(year: 2027, month: 2, day: 27)) == 2)
    }

    @Test func aProfileFromANewerVersionStillOpens() throws {
        let json = ##"{"name":"Ana","color":"#ff7d6e","timeZone":"Asia/Tokyo","together":{"year":2024,"month":3,"day":15},"mood":"feliz"}"##
        let profile = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        #expect(profile.together == Day(year: 2024, month: 3, day: 15))
        #expect(profile.birthday == nil)
    }
}
