import CryptoKit
import Foundation
import Testing
@testable import RefillCore

@Suite struct Recognising {
    @Test(arguments: [
        ("First name *", Kind.firstName), ("Fornavn", .firstName), ("Surname", .lastName), ("Work email", .email),
        ("E-mail", .email), ("What's your email?", .email), ("Company email", .email), ("Email address", .email),
        ("Telefonnummer", .phone), ("Company name", .company), ("Virksomhed", .company), ("Name", .fullName),
        ("Your name", .fullName), ("Company address", .street), ("Address line 2", .street2), ("By", .city),
        ("Postnr.", .postalCode), ("CVR-nummer", .vat), ("Fødselsdato", .birthday), ("Straße", .street),
        ("billing_city", .city), ("customerEmailInput", .email), ("addr1", .street), ("address2", .street2),
    ])
    func kinds(text: String, kind: Kind) { #expect(Identifier.kind(of: text) == kind) }

    @Test(arguments: ["Project name", "Referred by", "Company size", "Phone country code", "Email subject",
                      "How did you hear about our company?", "IP address", "Message", ""])
    func notAKind(text: String) { #expect(Identifier.kind(of: text) == nil) }

    @Test func labelBeatsID() {
        let id = Identifier.identify(FormField(id: 0, label: "Project name", domID: "name"))
        #expect(id.kind == nil && id.name == "Project name")
    }

    @Test func foreignLabelUsesID() {
        #expect(Identifier.identify(FormField(id: 0, label: "Sähköposti", domID: "email")).kind == .email)
    }

    @Test func fallsBackToWhatThereIs() {
        #expect(Identifier.identify(FormField(id: 0, placeholder: "jane@example.com")).kind == .email)
        #expect(Identifier.identify(FormField(id: 0, placeholder: "+45 12 34 56 78")).kind == .phone)
        #expect(Identifier.identify(FormField(id: 0, domID: "field_38", nearby: "City")).kind == .city)
        #expect(Identifier.identify(FormField(id: 0, domID: "billing_city")).name == "Billing city")
        #expect(!Identifier.identify(FormField(id: 0, domID: ":r1f:")).isNamed)
        #expect(!Identifier.identify(FormField(id: 0, domID: "input-4")).isNamed)
    }
}

@Suite struct Refusing {
    @Test(arguments: [
        ("Password", Refusal.password), ("Adgangskode", .password), ("Card number", .card), ("CVC", .card),
        ("Verification code", .oneTimeCode), ("CPR-nummer", .nationalID), ("cc-number", .card),
    ])
    func labels(text: String, refusal: Refusal) {
        #expect(Identifier.identify(FormField(id: 0, label: text)).refusal == refusal)
    }

    @Test func secureAndValues() {
        #expect(Identifier.identify(FormField(id: 0, label: "Anything", isSecure: true)).refusal == .password)
        #expect(Identifier.identify(FormField(id: 0, label: "Note", value: "4242 4242 4242 4242")).refusal == .card)
        #expect(Identifier.identify(FormField(id: 0, label: "EAN", value: "5790000000005")).refusal == nil)
        #expect(Identifier.identify(FormField(id: 0, label: "Phone", value: "+45 12345678")).refusal == nil)
    }

    @Test func neverReachesTheVault() {
        var vault = Vault()
        vault.save("hunter2", for: Identifier.identify(FormField(id: 0, label: "Password")), host: "a.com", profile: vault.profiles[0].id)
        vault.save("4242424242424242", for: Identifier.identify(FormField(id: 1, label: "Note")), host: "a.com", profile: vault.profiles[0].id)
        #expect(vault.slots.isEmpty)
    }
}

@Suite struct Saving {
    let email = Identifier.identify(FormField(id: 0, label: "Email"))

    @Test func fillsWhatWasSaved() {
        var vault = Vault()
        vault.save("a@a.com", for: email, host: "a.com", profile: vault.profiles[0].id)
        let field = FormField(id: 3, label: "Arbejds e-mail")
        guard case .fill(_, let value) = Offer.make(for: field, identity: Identifier.identify(field), host: "b.com", vault: vault, profile: vault.profiles[0].id)
        else { Issue.record("expected a fill"); return }
        #expect(value.text == "a@a.com")
    }

    @Test func profilesShareValues() {
        var vault = Vault()
        let street = Identifier.identify(FormField(id: 1, label: "Address"))
        let personal = vault.profiles[0].id
        vault.save("me@x.com", for: email, host: "", profile: personal)
        vault.save("Home Road 1", for: street, host: "", profile: personal)
        vault.profiles.append(Profile(name: "Business", choices: vault.profiles[0].choices))
        let business = vault.profiles[1].id
        vault.save("work@x.com", for: email, host: "", profile: business)
        let slot = vault.slots[0]
        #expect(vault.value(of: slot, in: personal)?.text == "me@x.com")
        #expect(vault.value(of: slot, in: business)?.text == "work@x.com")
        vault.slots[1].values[0].text = "Home Road 2"
        #expect(vault.value(of: vault.slots[1], in: business)?.text == "Home Road 2")
        vault.slots[1].values = []
        vault.tidy()
        #expect(vault.profiles.allSatisfy { $0.choices.count == 1 })
    }

    @Test func coverageCountsWhatAProfileCanAnswer() {
        var vault = Vault()
        let profile = vault.profiles[0].id
        vault.save("me@x.com", for: email, host: "", profile: profile)
        vault.save("Denmark", for: Identifier.identify(FormField(id: 0, label: "Country")), host: "", profile: profile)
        var radios = FormField(id: 2, control: .options, label: "Country")
        radios.options = [.init(id: 2, title: "Sweden"), .init(id: 3, title: "Norway")]
        let fields = [FormField(id: 0, label: "Email"), FormField(id: 1, label: "City"), radios, FormField(id: 4, label: "Password", isSecure: true)]
        func coverage(_ fields: [FormField]) -> Coverage {
            Coverage.of(profile, fields.map { ($0, Identifier.identify($0)) }, host: "", vault: vault)
        }
        #expect(coverage(fields) == Coverage(answered: 1, total: 3))
        #expect(coverage([fields[0], fields[3]]).isFull)
    }

    @Test func aChangedAnswerSaysWhatItReplaces() {
        var vault = Vault()
        vault.save("old@x.com", for: email, host: "", profile: vault.profiles[0].id)
        let field = FormField(id: 0, label: "Email", value: "new@x.com")
        guard case .save(_, let replaces) = Offer.make(for: field, identity: email, host: "", vault: vault, profile: vault.profiles[0].id)
        else { Issue.record("expected a save"); return }
        #expect(replaces?.text == "old@x.com")
    }

    @Test func opensTheFirstVersionsFile() throws {
        let slot = UUID(), old = UUID(), new = UUID()
        let json = """
        {"version":1,"links":{"a.com|label:mail":"\(slot)"},"slots":[{"id":"\(slot)","kind":"email","name":"Email","values":[
        {"id":"\(old)","text":"old@x.com","hosts":["a.com"],"lastUsed":1},{"id":"\(new)","text":"new@x.com","hosts":[],"lastUsed":2}]}]}
        """
        let vault = try JSONDecoder().decode(Vault.self, from: Data(json.utf8))
        #expect(vault.profiles.map(\.name) == ["Personal"])
        #expect(vault.value(of: vault.slots[0], in: vault.profiles[0].id)?.text == "new@x.com")
        #expect(vault.slots[0].values.count == 2 && vault.links.count == 1)
        #expect(try JSONDecoder().decode(Vault.self, from: JSONEncoder().encode(vault)) == vault)
    }

    @Test func savingTwiceKeepsOneCopy() {
        var vault = Vault()
        vault.save("a@a.com", for: email, host: "a.com", profile: vault.profiles[0].id)
        vault.save(" a@a.com ", for: email, host: "b.com", profile: vault.profiles[0].id)
        #expect(vault.slots[0].values.count == 1)
    }

    @Test func sameAnswerInAnotherLanguageIsKnown() {
        var vault = Vault()
        let field = FormField(id: 0, control: .choice, label: "Nationalitet", value: "Danmark")
        let identity = Identifier.identify(field)
        vault.save("Denmark", for: identity, host: "a.com", profile: vault.profiles[0].id)
        #expect(Offer.make(for: field, identity: identity, host: "b.com", vault: vault, profile: vault.profiles[0].id) == .known(slot: vault.slots[0]))
    }

    @Test func customAndLinkedFields() {
        var vault = Vault()
        let project = Identifier.identify(FormField(id: 0, label: "Project name"))
        let slot = vault.save("Refill", for: project, host: "a.com", profile: vault.profiles[0].id)!
        #expect(vault.slot(for: Identifier.identify(FormField(id: 9, label: "project name:")), host: "b.com")?.id == slot)
        let odd = Identifier.identify(FormField(id: 4, label: "Workspace"))
        #expect(vault.slot(for: odd, host: "a.com") == nil)
        vault.link(odd, host: "a.com", to: slot)
        #expect(vault.slot(for: odd, host: "a.com")?.id == slot)
        #expect(vault.slot(for: odd, host: "b.com") == nil)
    }

    @Test func unfinishedMenuIsEmpty() {
        #expect(FormField(id: 0, control: .choice, value: "Vælg land").entered == "")
        #expect(FormField(id: 0, control: .choice, value: "Denmark").entered == "Denmark")
        #expect(FormField(id: 0, value: "Choose life").entered == "Choose life")
    }
}

@Suite struct Storing {
    @Test func encryptedRoundTrip() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "refill-\(UUID()).vault")
        defer { try? FileManager.default.removeItem(at: file) }
        var vault = Vault()
        vault.save("Ada Lovelace", for: Identifier.identify(FormField(id: 0, label: "Name")), host: "a.com", profile: vault.profiles[0].id)
        let key = SymmetricKey(size: .bits256)
        try VaultStore(file: file, key: key).write(vault)
        #expect(try VaultStore(file: file, key: key).load() == vault)
        #expect(try Data(contentsOf: file).range(of: Data("Lovelace".utf8)) == nil)
        #expect(throws: VaultStore.Failure.self) { try VaultStore(file: file, key: SymmetricKey(size: .bits256)).load() }
    }
}

@Suite struct Building {
    /// The shape of a Danish travel form: labels under the inputs, number boxes, radio buttons with a loose heading.
    let form: [RawControl] = [
        .init(id: 0, shape: .text, label: "Efternavn*"),
        .init(id: 1, shape: .radio, label: "Mand", before: ["Køn*"]), .init(id: 2, shape: .radio, label: "Kvinde", isOn: true),
        .init(id: 3, shape: .radio, label: "Andet"),
        .init(id: 4, shape: .number, label: "Dag", before: ["Fødselsdag*"], value: "21"),
        .init(id: 5, shape: .number, label: "Måned", before: ["Dag"], value: "6"),
        .init(id: 6, shape: .number, label: "År", before: ["Måned"], value: "1985"),
        .init(id: 7, shape: .menu, label: "Nationalitet*", before: ["År"], value: "Danmark"),
        .init(id: 8, shape: .radio, label: "Standard", before: ["Billettype"]), .init(id: 9, shape: .radio, label: "Fleks"),
        .init(id: 10, shape: .other("slider"), label: "Fleksibilitet"),
    ]

    @Test func groupsQuestions() {
        let (fields, skipped) = FormBuilder.fields(form)
        #expect(fields.map { Identifier.identify($0).kind } == [.lastName, .gender, .birthday, .nationality, nil])
        #expect(fields[1].entered == "Kvinde" && fields[1].options.count == 3)
        #expect(fields[2].entered == "1985-06-21")
        #expect(Identifier.identify(fields[4]).name == "Billettype")
        #expect(skipped == ["Fleksibilitet (slider)"])
    }

    @Test func partsWithoutLabels() {
        let raws: [RawControl] = [
            .init(id: 0, shape: .text, before: ["Fødselsdag"], after: "Dag"), .init(id: 1, shape: .text, before: ["Dag"], after: "Måned"),
            .init(id: 2, shape: .text, before: ["Måned"], after: "År"),
        ]
        #expect(FormBuilder.fields(raws).fields.map(\.control) == [.dateParts])
        let ids: [RawControl] = ["birth_month", "birth_day", "birth_year"].enumerated().map { .init(id: $0, shape: .menu, domID: $1) }
        #expect(FormBuilder.fields(ids).fields.map { Identifier.identify($0).kind } == [.birthday])
    }

    @Test func ordinaryFieldsStayApart() {
        let raws: [RawControl] = [.init(id: 0, shape: .text, label: "First name"), .init(id: 1, shape: .text, label: "Birth year"),
                                  .init(id: 2, shape: .text, label: "Email")]
        #expect(FormBuilder.fields(raws).fields.count == 3)
    }

    @Test func oneBirthdayFitsEveryShape() {
        let parts = FormBuilder.fields(form).fields[2]
        #expect(parts.steps(for: "1990-03-04", kind: .birthday) == [.write(4, "4"), .write(5, "3"), .write(6, "1990")])
        let us = FormField(id: 1, label: "Birthday", placeholder: "MM/DD/YYYY")
        #expect(us.steps(for: "1990-03-04", kind: .birthday) == [.write(1, "03/04/1990")])
        #expect(FormField(id: 1, control: .date).steps(for: "1990-03-04", kind: .birthday) == [.date(1, "1990-03-04")])
        var typed = us
        typed.value = "03/04/1990"
        #expect(typed.answer(.birthday) == "1990-03-04")
    }

    @Test func dates() {
        let danish = Locale(identifier: "da_DK"), american = Locale(identifier: "en_US")
        #expect(Dates.parse("21-06-1985", locale: danish) == "1985-06-21")
        #expect(Dates.parse("6/21/1985", locale: american) == "1985-06-21")
        #expect(Dates.parse("31-02-1985", locale: danish) == nil)
        #expect(Dates.write("1985-06-21", pattern: "dd/mm/åååå") == "21/06/1985")
        #expect(Dates.write("1985-06-21", locale: american) == "06/21/1985")
    }

    @Test func optionsInOtherLanguages() {
        let countries = ["Vælg", "Tyskland", "Danmark", "Norge"]
        #expect(Answers.match(Answers.names(for: "Denmark", kind: .country), in: countries) == 2)
        #expect(Answers.match(Answers.names(for: "Danmark", kind: .nationality), in: ["DE", "DK"]) == 1)
        #expect(Answers.match(Answers.names(for: "Denmark", kind: .country), in: ["Germany (+49)", "Denmark (+45)"]) == 1)
        #expect(Answers.match(Answers.names(for: "Mand", kind: .gender), in: ["Female", "Male"]) == 1)
        #expect(Answers.match(Answers.names(for: "Atlantis", kind: .country), in: countries) == nil)
        #expect(Answers.match(Answers.names(of: .month, "1985-06-21"), in: ["May", "June"]) == 1)
    }
}
