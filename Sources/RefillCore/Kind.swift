import Foundation

/// The things forms commonly ask for. Anything else becomes a slot named after its label.
public enum Kind: String, Codable, CaseIterable, Sendable {
    // The order settles ties between phrases of equal length.
    case email, phone, firstName, middleName, lastName, gender, nationality, vat, website, linkedin, jobTitle, birthday
    case postalCode, city, country, state, street2, street, company, username, fullName

    public var name: String {
        switch self {
        case .email: "Email"
        case .phone: "Phone"
        case .firstName: "First name"
        case .middleName: "Middle name"
        case .lastName: "Last name"
        case .gender: "Gender"
        case .nationality: "Nationality"
        case .vat: "VAT number"
        case .website: "Website"
        case .linkedin: "LinkedIn"
        case .jobTitle: "Job title"
        case .birthday: "Date of birth"
        case .postalCode: "Postal code"
        case .city: "City"
        case .country: "Country"
        case .state: "State or region"
        case .street2: "Address line 2"
        case .street: "Street address"
        case .company: "Company"
        case .username: "Username"
        case .fullName: "Full name"
        }
    }

    public var symbol: String {
        switch self {
        case .email: "envelope"
        case .phone: "phone"
        case .firstName, .middleName, .lastName, .fullName, .gender: "person"
        case .username: "at"
        case .vat: "number"
        case .website: "globe"
        case .linkedin: "link"
        case .jobTitle: "briefcase"
        case .birthday: "calendar"
        case .postalCode: "mappin"
        case .city, .company: "building.2"
        case .country, .state, .nationality: "flag"
        case .street, .street2: "house"
        }
    }

    /// Too vague to trust from a field's id when its label says something else ("Project name", id "name").
    var isVague: Bool { self == .fullName || self == .state || self == .company }

    /// Lowercase, without accents, words separated by spaces. Numbers stand alone: "addr1" is "addr 1".
    var phrases: [String] {
        switch self {
        case .email: ["email", "e mail", "mail", "email address", "e mail address", "mail address", "emailadresse",
                      "e mail adresse", "mailadresse", "epost", "e post", "adresse e mail", "adresse email", "correo",
                      "correo electronico", "courriel"]
        case .phone: ["phone", "telephone", "mobile", "cell", "tel", "tlf", "telefon", "mobil", "phone number",
                      "telephone number", "mobile number", "mobile phone", "cell phone", "telefonnummer",
                      "mobilnummer", "telefon nummer", "phonenumber", "handynummer", "telefono", "telefon nr", "tlf nr"]
        case .firstName: ["first name", "firstname", "fname", "given name", "forename", "fornavn", "vorname",
                          "prenom", "nombre", "voornaam", "etunimi"]
        case .lastName: ["last name", "lastname", "lname", "surname", "family name", "efternavn", "nachname",
                         "nom de famille", "apellido", "apellidos", "etternavn", "achternaam", "efternamn"]
        case .middleName: ["middle name", "middlename", "mellemnavn", "zweiter vorname", "deuxieme prenom", "mellannamn"]
        case .gender: ["gender", "sex", "kon", "geschlecht", "sexe", "sexo", "kjonn", "kjoenn"]
        case .nationality: ["nationality", "nationalitet", "citizenship", "statsborgerskab", "nationalitat", "nationalite",
                            "nacionalidad", "staatsangehorigkeit"]
        case .vat: ["vat", "vat number", "vat no", "vat id", "tax id", "tax number", "cvr", "cvr nummer", "cvr nr",
                    "momsnummer", "moms nummer", "ust id", "ust idnr", "umsatzsteuer id", "cvrnummer", "vatnumber"]
        case .website: ["website", "web site", "url", "homepage", "web address", "hjemmeside", "webseite", "site web",
                        "website url", "webpage", "websted"]
        case .linkedin: ["linkedin", "linked in", "linkedin url", "linkedin profile", "linkedin profil",
                         "linkedin profile url"]
        case .jobTitle: ["job title", "jobtitle", "position", "job role", "role", "stilling", "jobtitel", "titel",
                         "stillingsbetegnelse", "occupation"]
        case .birthday: ["date of birth", "birth date", "birthdate", "birthday", "dob", "fodselsdag", "fodselsdato",
                         "geburtsdatum", "date de naissance"]
        case .postalCode: ["zip", "zip code", "zipcode", "postal code", "postalcode", "postcode", "post code",
                           "postnummer", "postnr", "post nr", "plz", "postleitzahl", "code postal", "codigo postal"]
        case .city: ["city", "town", "town city", "city town", "by", "stadt", "ort", "ville", "ciudad", "locality", "bynavn", "stad"]
        case .country: ["country", "country region", "land", "pays", "pais"]
        case .state: ["state", "region", "province", "state province", "state region", "county", "bundesland"]
        case .street2: ["address 2", "address line 2", "addr 2", "street 2", "apartment", "apt", "suite", "adresse 2",
                        "adresselinje 2", "apartment suite", "apt suite", "floor", "etage"]
        case .street: ["address", "address 1", "address line 1", "address line", "addr", "addr 1", "street", "street 1",
                       "street address", "streetaddress", "street name", "adresse", "adresse 1", "adresselinje 1",
                       "vejnavn", "vej", "strasse", "street and number", "vej og nummer", "direccion", "straat"]
        case .company: ["company", "company name", "companyname", "organisation", "organization", "organisation name",
                        "organization name", "business name", "firma", "firmanavn", "virksomhed", "virksomhedsnavn",
                        "unternehmen", "entreprise", "employer", "firmenname", "empresa"]
        case .username: ["username", "user name", "brugernavn", "benutzername"]
        case .fullName: ["name", "full name", "fullname", "navn", "fulde navn", "first and last name", "naam", "namn",
                         "contact person", "kontaktperson", "fornavn og efternavn", "for og efternavn", "nom complet"]
        }
    }
}

/// Fields Refill leaves alone: it never reads, shows, saves or fills them.
public enum Refusal: String, Sendable {
    case password, card, oneTimeCode, nationalID

    public var name: String {
        switch self {
        case .password: "password"
        case .card: "card details"
        case .oneTimeCode: "one-time code"
        case .nationalID: "national ID"
        }
    }

    var phrases: [String] {
        switch self {
        case .password: ["password", "passwd", "pwd", "passcode", "passphrase", "kodeord", "adgangskode", "passwort",
                         "mot de passe", "contrasena", "pin", "pin code", "pinkode", "secret", "api key", "wachtwoord"]
        case .card: ["card number", "cardnumber", "credit card", "debit card", "cc number", "cc num", "cc name", "cc csc",
                     "cc exp", "kortnummer", "kartennummer", "cvc", "cvv", "cvv 2", "security code", "sikkerhedskode",
                     "kontrolcifre", "card expiry", "mm yy"]
        case .oneTimeCode: ["one time code", "onetimecode", "one time password", "otp", "verification code", "engangskode",
                            "2 fa", "two factor", "authentication code", "bekraeftelseskode"]
        case .nationalID: ["cpr", "cpr nummer", "cpr nr", "cprnummer", "ssn", "social security", "personnummer",
                           "national id", "passport number", "pasnummer"]
        }
    }

    public static let all: [Refusal] = [.oneTimeCode, .password, .card, .nationalID]
}
