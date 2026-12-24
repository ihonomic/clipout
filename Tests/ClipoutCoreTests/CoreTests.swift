import Foundation
import Testing
@testable import ClipoutCore

@Test func cleanJoinsLinesFromWebPagesAndPDFs() {
    #expect(Sentence.clean("  Also wird das\nnoch   was\r\nmit mir? ") == "Also wird das noch was mit mir?")
}

@Test func tokensRoundTripAndKeepCompoundWords() {
    let s = "Ost-West: geht's gut?"
    let tokens = Sentence.tokens(s)
    #expect(tokens.map(\.text).joined() == s)
    #expect(tokens.filter(\.isWord).map(\.text) == ["Ost-West", "geht's", "gut"])
}

@Test func clozeHidesOnlyTheChosenWords() {
    let s = "Der Trabi war laut."
    let trabi = Sentence.tokens(s).firstIndex { $0.text == "Trabi" }!
    #expect(Sentence.clozeHTML(s, hidden: [trabi]) == "Der {{c1::Trabi}} war laut.")
}

@Test func clozeIgnoresIndicesOfSpacesAndPunctuation() {
    #expect(Sentence.clozeHTML("Ja, gut.", hidden: [1, 3]) == "Ja, gut.")
}

@Test func basicNoteHasSentenceTranslationAudioAndSource() {
    let draft = CardDraft(sentence: "Das ist <neu>", translation: "That is new",
                          sourceURL: "https://zdf.de/a?b=1&c=2", sourceTitle: "ZDF",
                          audioFile: "clipout-1.m4a")
    let note = CardModels.note(for: draft, deck: "Clipout")
    #expect(note.modelName == CardModels.basic)
    #expect(note.deckName == "Clipout")
    #expect(note.fields["Sentence"] == "Das ist &lt;neu&gt;")
    #expect(note.fields["Translation"] == "That is new")
    #expect(note.fields["Audio"] == "[sound:clipout-1.m4a]")
    #expect(note.fields["Source"] == "<a href=\"https://zdf.de/a?b=1&amp;c=2\">ZDF</a>")
    #expect(note.fields["Text"] == nil)
    #expect(note.tags == ["clipout"])
    #expect(Set(note.fields.keys) == Set(CardModels.basicFields))
}

@Test func hiddenWordsMakeAClozeNote() {
    let s = "Der Trabi war laut."
    let trabi = Sentence.tokens(s).firstIndex { $0.text == "Trabi" }!
    let note = CardModels.note(for: CardDraft(sentence: s, hiddenWords: [trabi]), deck: "D")
    #expect(note.modelName == CardModels.cloze)
    #expect(note.fields["Text"] == "Der {{c1::Trabi}} war laut.")
    #expect(Set(note.fields.keys) == Set(CardModels.clozeFields))
}

@Test func translationAndAudioAreOnTheBackOnly() {
    // audio in front only inside the listening block
    for front in [CardModels.basicFront, CardModels.clozeFront] {
        let reading = front.replacingOccurrences(of: #"\{\{#Listening\}\}.*?\{\{/Listening\}\}"#,
                                                 with: "", options: .regularExpression)
        #expect(!front.contains("{{Translation}}") && !reading.contains("{{Audio}}"))
    }
    for back in [CardModels.basicBack, CardModels.clozeBack] {
        #expect(back.contains("{{Translation}}") && back.contains("{{Audio}}"))
    }
}

@Test func sourceWithoutURLIsPlainText() {
    let note = CardModels.note(for: CardDraft(sentence: "x", sourceTitle: "Vorschau – Buch.pdf"), deck: "D")
    #expect(note.fields["Source"] == "Vorschau – Buch.pdf")
}

@Test func historyMovesRepeatedTextToTheTop() {
    let a = ClipItem(kind: .text, text: "eins")
    let b = ClipItem(kind: .text, text: "zwei")
    let again = ClipItem(kind: .text, text: " eins ")
    let (list, dropped) = History.inserting(again, into: [b, a], limit: 10)
    #expect(list.map(\.id) == [again.id, b.id])
    #expect(dropped.map(\.id) == [a.id])
}

@Test func historyRespectsTheLimit() {
    let old = (0..<3).map { ClipItem(kind: .text, text: "\($0)") }
    let new = ClipItem(kind: .image, imageFile: "x.png")
    let (list, dropped) = History.inserting(new, into: old, limit: 3)
    #expect(list.count == 3 && list.first == new)
    #expect(dropped == [old[2]])
}

@Test func passwordsAreNeverStored() {
    #expect(PasteboardRules.shouldIgnore(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"], appBundleID: nil))
    #expect(PasteboardRules.shouldIgnore(types: ["public.utf8-plain-text"], appBundleID: "com.apple.Passwords"))
    #expect(!PasteboardRules.shouldIgnore(types: ["public.utf8-plain-text"], appBundleID: "com.google.Chrome"))
}

@Test func requestEnvelopeMatchesAnkiConnect() throws {
    struct P: Encodable { let deck: String }
    let data = try JSONEncoder().encode(AnkiRequest(action: "createDeck", params: P(deck: "Clipout")))
    let object = try JSONSerialization.jsonObject(with: data)
    let json = try #require(object as? [String: Any])
    #expect(json["action"] as? String == "createDeck")
    #expect(json["version"] as? Int == 6)
    #expect((json["params"] as? [String: String])?["deck"] == "Clipout")
}

@Test func responsesAndErrorsDecode() throws {
    let ok = try JSONDecoder().decode(AnkiResponse<Int>.self, from: Data(#"{"result": 6, "error": null}"#.utf8))
    #expect(ok.result == 6 && ok.error == nil)
    let ignored = try JSONDecoder().decode(AnkiResponse<Ignored>.self, from: Data(#"{"result": {"a": [1]}, "error": null}"#.utf8))
    #expect(ignored.error == nil)
    #expect(AnkiError("cannot create note because it is a duplicate").isDuplicate)
    #expect(AnkiError("Close the affected editor before this API write").isEditorOpen)
}

// MARK: - Wiktionary

private let abstimmungen = #"""
{"de":[{"partOfSpeech":"Noun","language":"German","definitions":[{"definition":"<span class=\"form-of-definition use-with-mention\" about=\"#mwt4\" typeof=\"mw:Transclusion\"><a rel=\"mw:WikiLink\" href=\"/wiki/Appendix:Glossary#plural_number\" title=\"Appendix:Glossary\">plural</a> of <span class=\"form-of-definition-link\"><i class=\"Latn mention\" lang=\"de\"><a rel=\"mw:WikiLink\" href=\"/wiki/Abstimmung#German\" title=\"Abstimmung\">Abstimmung</a></i></span></span>"}]}]}
"""#

private let abstimmung = #"""
{"en":[{"partOfSpeech":"Noun","language":"English","definitions":[{"definition":"not this"}]}],
 "de":[{"partOfSpeech":"Noun","language":"German","definitions":[
   {"definition":"<a rel=\"mw:WikiLink\" href=\"/wiki/vote\" title=\"vote\">vote</a>"},
   {"definition":"<a href=\"/wiki/co-ordination\">co-ordination</a>, <a href=\"/wiki/agreement\">agreement</a> &amp; more"},
   {"definition":""},
   {"definition":"<a>vote</a>"},
   {"definition":"third"},{"definition":"fourth"}]}]}
"""#

@Test func inflectedFormPointsToItsLemma() throws {
    let parsed = try #require(Wiktionary.parse(Data(abstimmungen.utf8), language: "de"))
    #expect(parsed.definitions.isEmpty)
    #expect(parsed.lemma == "Abstimmung")
}

@Test func definitionsArePlainTextInTheStudiedLanguage() throws {
    let parsed = try #require(Wiktionary.parse(Data(abstimmung.utf8), language: "de"))
    #expect(parsed.definitions == ["vote", "co-ordination, agreement & more", "third"])
    #expect(parsed.lemma == nil)
    #expect(Wiktionary.parse(Data(abstimmung.utf8), language: "fr") == nil)
}

@Test func wiktionaryURLEncodesUmlautsAndSlashes() {
    #expect(Wiktionary.url(for: "schmälert")?.absoluteString
            == "https://en.wiktionary.org/api/rest_v1/page/definition/schm%C3%A4lert")
    #expect(Wiktionary.url(for: "a/b")?.absoluteString.hasSuffix("/a%2Fb") == true)
}

@Test func explanationsGoOnTheBackAsHTML() {
    let e = WordExplanation(word: "Abstimmungen", lemma: "Abstimmung", definitions: ["vote", "<agreement>"])
    #expect(e.html == "<b>Abstimmungen (Abstimmung)</b>: vote; &lt;agreement&gt;")
    let note = CardModels.note(for: CardDraft(sentence: "x", explanations: [e, WordExplanation(word: "keineswegs", definitions: ["in no way"])]), deck: "D")
    #expect(note.fields["Meaning"] == e.html + "<br><b>keineswegs</b>: in no way")
    #expect(CardModels.basicBack.contains("{{Meaning}}") && !CardModels.basicFront.contains("{{Meaning}}"))
}

// MARK: - Listening cards

@Test func listeningCardHidesTheSentenceInFront() {
    let note = CardModels.note(for: CardDraft(sentence: "Hallo", audioFile: "a.m4a", listening: true), deck: "D")
    #expect(note.fields["Listening"] == "yes")
    #expect(CardModels.basicFront.contains("{{^Listening}}<div class=\"sentence\">{{Sentence}}</div>{{/Listening}}"))
    #expect(CardModels.basicFront.contains("{{#Listening}}<div class=\"hint\">🎧</div>{{Audio}}{{/Listening}}"))
    #expect(CardModels.basicBack.contains("{{#Listening}}<div class=\"sentence\">{{Sentence}}</div>{{/Listening}}"))
}

@Test func listeningWithoutAudioFallsBackToReading() {
    // otherwise the front would be empty and Anki would refuse the note
    let note = CardModels.note(for: CardDraft(sentence: "Hallo", listening: true), deck: "D")
    #expect(note.fields["Listening"] == "")
}

@Test func everyFieldIsFilledForBothNoteTypes() {
    let basic = CardModels.note(for: CardDraft(sentence: "a"), deck: "D")
    let cloze = CardModels.note(for: CardDraft(sentence: "a b", hiddenWords: [0]), deck: "D")
    #expect(Set(basic.fields.keys) == Set(CardModels.basicFields))
    #expect(Set(cloze.fields.keys) == Set(CardModels.clozeFields))
}

// MARK: - Security

@Test func onlyWebURLsBecomeLinksOnTheCard() {
    // Anki runs JavaScript in cards: a javascript: link must not get through
    let evil = CardModels.note(for: CardDraft(sentence: "x", sourceURL: "javascript:alert(1)", sourceTitle: "Seite"), deck: "D")
    #expect(evil.fields["Source"] == "Seite – javascript:alert(1)")
    #expect(evil.fields["Source"]?.contains("href") == false)
    let web = CardModels.note(for: CardDraft(sentence: "x", sourceURL: "HTTPS://zdf.de", sourceTitle: "ZDF"), deck: "D")
    #expect(web.fields["Source"] == "<a href=\"HTTPS://zdf.de\">ZDF</a>")
}

@Test func everyUserTextIsEscaped() {
    let bad = "<img src=x onerror=alert(1)>"
    let draft = CardDraft(sentence: bad, translation: bad, hiddenWords: [], sourceURL: "https://a.de/\"><script>",
                          sourceTitle: bad, explanations: [WordExplanation(word: bad, lemma: bad, definitions: [bad])])
    for (name, value) in CardModels.note(for: draft, deck: "D").fields where name != "Audio" && name != "Image" {
        #expect(!value.contains("<img src=x") && !value.contains("<script>"), "Feld \(name): \(value)")
    }
    let cloze = CardModels.note(for: CardDraft(sentence: "Hallo <b>Welt</b>", hiddenWords: [0]), deck: "D")
    #expect(cloze.fields["Text"]?.contains("<b>") == false)
}

@Test(arguments: [
    "sk-proj-AbCdEf1234567890xyzABCDEF",
    "ghp_ABCDEFghijklmnop1234567890",
    "AKIAIOSFODNN7EXAMPLE",
    "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc",
    "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk=",
    "export API_KEY=abc123",
    "Passwort: Sommer2024!",
    "aB3dE5fG7hJ9kL1mN",
    "483920",
    "4839-20",
    "2025",   // a bare number looks like a PIN; useless for learning anyway
])
func secretsAreRecognized(_ text: String) {
    #expect(SecretDetector.looksSecret(text))
}

@Test(arguments: [
    "Also wird das noch was mit mir?",
    "Donaudampfschifffahrtsgesellschaftskapitän",
    "Acht Artikel. Acht separate Abstimmungen.",
    "Das Treffen ist am 12.03.2025 um 14 Uhr.",
    "keineswegs",
])
func languageTextIsNotASecret(_ text: String) {
    #expect(!SecretDetector.looksSecret(text))
}

@Test func oldEntriesArePruned() {
    let now = Date()
    let fresh = ClipItem(date: now.addingTimeInterval(-86_400), kind: .text, text: "neu")
    let old = ClipItem(date: now.addingTimeInterval(-8 * 86_400), kind: .text, text: "alt")
    let (kept, dropped) = History.pruned([fresh, old], keepingDays: 7, now: now)
    #expect(kept == [fresh] && dropped == [old])
    #expect(History.pruned([fresh, old], keepingDays: 0, now: now).list.count == 2)
}

// MARK: - Custom patterns

@Test func customPatternsMatchTextOrRegex() {
    #expect(CustomPattern.matches("Meine Kundennummer KD-4471", "kundennummer"))
    #expect(CustomPattern.matches("Ihr Gehalt beträgt", "GEHALT"))
    #expect(CustomPattern.matches("Ticket ABC-123 erledigt", "/[A-Z]{3}-\\d{3}/"))
    #expect(!CustomPattern.matches("Also wird das noch was?", "kundennummer"))
    #expect(!CustomPattern.matches("alles", "/[unclosed/"))      // invalid: never matches
    #expect(!CustomPattern.matches("alles", " "))                // empty: never matches
}

@Test func customPatternsAreValidated() {
    #expect(CustomPattern.problem("Firma GmbH") == nil)
    #expect(CustomPattern.problem("/\\d{4}/") == nil)
    #expect(CustomPattern.problem("/[x/") == "Ungültiger regulärer Ausdruck")
    #expect(CustomPattern.problem("") == "Leeres Muster")
    #expect(CustomPattern.problem("a") == "Zu kurz: mindestens 2 Zeichen")
}

@Test func customPatternsKeepTextOutOfTheHistory() {
    #expect(SecretDetector.looksSecret("Projekt Falke startet morgen", custom: ["projekt falke"]))
    #expect(!SecretDetector.looksSecret("Projekt Falke startet morgen"))
    #expect(SecretDetector.builtInRules.allSatisfy { (try? NSRegularExpression(pattern: $0.pattern)) != nil })
}

// MARK: - Language-neutral note types

@Test func fieldNamesAreEnglishWhateverLanguageYouLearn() {
    let all = CardModels.basicFields + CardModels.clozeFields + [CardModels.basic, CardModels.cloze]
    for name in all {
        #expect(name.allSatisfy { $0.isASCII }, "\(name)")
    }
    for template in [CardModels.basicFront, CardModels.basicBack, CardModels.clozeFront, CardModels.clozeBack] {
        #expect(!template.contains("Hör") && !template.contains("Satz") && !template.contains("Übersetzung"))
    }
}

@Test func notesQueuedByOldVersionsAreMigrated() {
    let old = AnkiNote(deckName: "D", modelName: "Clipout Lücke",
                       fields: ["Text": "a", "Übersetzung": "b", "Hören": "ja", "Quelle": "q", "Bild": "", "Erklärung": "", "Audio": ""],
                       tags: ["clipout"])
    let note = old.migrated(clozeModel: "Clipout Cloze")
    #expect(note.modelName == "Clipout Cloze")
    #expect(Set(note.fields.keys) == Set(CardModels.clozeFields))
    #expect(note.fields["Listening"] == "yes" && note.fields["Translation"] == "b")
    #expect(old.migrated(clozeModel: "Clipout Lücke").modelName == "Clipout Lücke")
}

@Test func mediaRenameFollowsAnki() {
    // AnkiConnect stores "clipout-AB.mp3" as "clipout-ab.mp3"; the note has to say so too.
    let note = AnkiNote(deckName: "D", modelName: "Clipout",
                        fields: ["Audio": "[sound:clipout-AB.mp3]", "Image": "<img src=\"clipout-CD.png\">"],
                        tags: ["clipout"])
    let renamed = note.renamingMedia("clipout-AB.mp3", to: "clipout-ab.mp3")
    #expect(renamed.fields["Audio"] == "[sound:clipout-ab.mp3]")
    #expect(renamed.fields["Image"] == note.fields["Image"])
}

// MARK: - Writing corrections

@Test func correctionRowsAreReadFromWhatTheAIReturns() {
    let input = """
    ```
    #separator:tab
    {{c1::In dieser Sendung geht es::this show is about · Sendung + es geht um}} um einen Mann.\tOriginal: Dieser Sendung geht um eine Mann.<br>Tipp: „In dieser Sendung geht es um …“\tIn dieser Sendung geht es um einen Mann.\tAusdruck 2026-10-08
    {{c1::Als sie nach Deutschland zurückkam::when she came back · Verb am Ende}}, {{c2::hat sie::she did · Verb an Position 2}} entschieden.\tOriginal: Als sie kam zurück, sie entschieden.\t\tWortstellung Wortstellung
    ```
    """
    let (rows, problems) = Corrections.parse(input)
    #expect(problems.isEmpty)
    #expect(rows.count == 2)
    #expect(rows[0].sentence == "In dieser Sendung geht es um einen Mann.")
    #expect(rows[0].tags == ["Ausdruck", "2026-10-08"])
    #expect(rows[0].cardCount == 1)
    // An empty sentence column is filled from the gaps.
    #expect(rows[1].sentence == "Als sie nach Deutschland zurückkam, hat sie entschieden.")
    #expect(rows[1].cardCount == 2)
    #expect(Corrections.gaps(in: rows[0].text).first?.hint == "this show is about · Sendung + es geht um")
}

@Test func correctionLinesThatCantBeReadAreReported() {
    let input = """
    {{c1::geht es}} um Heiko    Original: geht um    Tipp
    Ein Satz ohne Lücke\tOriginal: …
    {{c1::kaputt}\tOriginal: …
    """
    let (rows, problems) = Corrections.parse(input)
    #expect(rows.isEmpty)
    // Tabs turned into spaces, no gap, broken braces.
    #expect(problems.map(\.reason) == [.missingColumns, .noGap, .brokenGap])
    #expect(problems.map(\.line) == [1, 2, 3])
}

@Test func correctionNoteEscapesHTMLButKeepsLineBreaks() {
    let row = CorrectionRow(text: "Er sagte {{c1::„ja“}} <script>x</script>",
                            backExtra: "Original: Er sagte ja<br/>Tipp: <b>Zitat</b> <img src=x onerror=alert(1)>",
                            sentence: "Er sagte „ja“", tags: ["Ausdruck"])
    let note = Corrections.note(for: row, deck: "Deutsch::Korrekturen", audioFile: "clipout-a.mp3")
    #expect(note.modelName == CardModels.correction)
    #expect(note.fields["Text"] == "Er sagte {{c1::„ja“}} &lt;script&gt;x&lt;/script&gt;")
    #expect(note.fields["Back Extra"] == "Original: Er sagte ja<br><span class=\"tip\">Tipp: <b>Zitat</b> &lt;img src=x onerror=alert(1)&gt;</span>")
    // Applied once only, and without a tip nothing changes.
    #expect(Corrections.highlightingTip(note.fields["Back Extra"]!) == note.fields["Back Extra"])
    #expect(Corrections.highlightingTip("Original: x") == "Original: x")
    #expect(note.fields["Audio"] == "[sound:clipout-a.mp3]")
    #expect(note.tags == ["clipout", "Ausdruck"])
}

@Test func gapCardBackPicksItsOwnTip() {
    #expect(CardModels.correctionBack.contains("function clipoutTipForGap"))
    #expect(CardModels.correctionBack.contains("<div id=\"clipout-gaps\" hidden>{{Text}}</div>"))
    // Anki reads {{ … }} as a field: the script must not contain any.
    let script = CardModels.tipForGapScript
    #expect(!script.contains("{{") && !script.contains("}}"))
}

@Test func gapCardBackKeepsItsHint() {
    #expect(CardModels.correctionBack.contains("id=\"clipout-hint\""))
    #expect(CardModels.tipForGapScript.contains("function clipoutHintForGap"))
}

@Test func switchedOffGapsGetNoCardAndLoseTheirTip() {
    let row = CorrectionRow(text: "Ich {{c1::bewerbe mich::apply · Reflexiv}} auf {{c2::eine}} {{c3::Stelle::job}}.",
                            backExtra: "Original: Ich bewerbe auf Stelle.<br>Tipp: (1) Es heißt sich bewerben. (3) Nomen groß.",
                            sentence: "Ich bewerbe mich auf eine Stelle.", tags: [])
    let fewer = row.withoutGaps([2, 3])
    #expect(fewer.text == "Ich {{c1::bewerbe mich::apply · Reflexiv}} auf eine Stelle.")
    #expect(fewer.cardCount == 1)
    #expect(fewer.backExtra == "Original: Ich bewerbe auf Stelle.<br>Tipp: (1) Es heißt sich bewerben.")
    let none = row.withoutGaps([1, 2, 3])
    #expect(none.cardCount == 0)
    #expect(none.backExtra == "Original: Ich bewerbe auf Stelle.")
    // An unnumbered tip belongs to the whole sentence and stays.
    var plain = row
    plain.backExtra = "Original: x<br>Tipp: Nomen groß."
    #expect(plain.withoutGaps([3]).backExtra == "Original: x<br>Tipp: Nomen groß.")
}

@Test func gapCardBackMarksTheOriginal() {
    #expect(CardModels.correctionBack.contains("<div id=\"clipout-sentence\" hidden>{{Sentence}}</div>"))
    #expect(CardModels.correctionCSS.contains(".wrong"))
    let script = CardModels.markOriginalScript
    #expect(!script.contains("{{") && !script.contains("}}"))
}

@Test func previewMarksTheWordsTheCorrectionChanged() {
    let marked = Corrections.markedOriginal("Wird das Prompt sich ändern verlangen?",
                                           fixed: "Muss der Prompt dafür geändert werden?")
    #expect(marked.filter(\.wrong).map(\.word) == ["Wird", "das", "sich", "ändern", "verlangen?"])
    #expect(Corrections.markedOriginal("Das kann ich nicht tragbar.", fixed: "Das kann ich nicht ertragen.")
        .filter(\.wrong).map(\.word) == ["tragbar."])
}

@Test func liveCheckReadsClaudesReply() {
    // Claude's real reply to one of the test sentences, in a code block.
    let reply = """
    ```json
    {"korrekt": false, "satz": "Es wird mit einem Magnetsensor ausgestattet.", "text": "Es {{c1::wird::will be · Passiv mit Hilfsverb}} mit einem Magnetsensor {{c2::ausgestattet::equipped · Partizip II am Satzende}}.", "tipp": "(1) „will“ kommt von „wollen“.", "tags": ["FalscherFreund", "Passiv", "Erfunden"]}
    ```
    """
    guard case .corrected(let sentence, let row)? = LiveCheck.parse(reply, original: "Es will ausrustet mit eine Magnetsensor.",
                                                                   date: "2026-12-01") else {
        Issue.record("not read"); return
    }
    #expect(sentence == "Es wird mit einem Magnetsensor ausgestattet.")
    #expect(row?.cardCount == 2)
    #expect(row?.backExtra == "Original: Es will ausrustet mit eine Magnetsensor.<br>Tipp: (1) „will“ kommt von „wollen“.")
    #expect(row?.tags == ["FalscherFreund", "Passiv", "2026-12-01"])
}

@Test func liveCheckKnowsARightSentenceAndBadReplies() {
    let right = #"{"korrekt": true, "satz": "Das sind die echten Modelle.", "text": "", "tipp": "", "tags": []}"#
    #expect(LiveCheck.parse(right, original: "Das sind die echten Modelle.", date: "x") == .correct)
    // Same sentence although "korrekt" is false: nothing to correct.
    let same = #"{"korrekt": false, "satz": "Das sind  die echten Modelle.", "text": "", "tipp": "", "tags": []}"#
    #expect(LiveCheck.parse(same, original: "Das sind die echten Modelle.", date: "x") == .correct)
    #expect(LiveCheck.parse("Ich kann das nicht.", original: "a", date: "x") == nil)
    // Gap markup left in the sentence (qwen3), gap text not matching it: corrected, but no card.
    let messy = #"{"korrekt": false, "satz": "Ich habe zwei Dateien {{c1::vorhanden::available}}.", "text": "Ich habe {{c1::drei}} Dateien.", "tipp": "", "tags": []}"#
    #expect(LiveCheck.parse(messy, original: "Ich habe zwei Dateien verfugt.", date: "x")
        == .corrected(sentence: "Ich habe zwei Dateien vorhanden.", row: nil))
}

@Test func practiceCountsOnlyTheExactSentence() {
    let sentence = "Ich habe zwei Dateien hinzugefügt."
    #expect(LiveCheck.matches(" Ich habe  zwei Dateien hinzugefügt. ", sentence))
    #expect(LiveCheck.matches("Ich habe zwei Dateien hinzugefügt", sentence))    // full stop at the end doesn't count
    #expect(LiveCheck.matches("Ich bin aus Deutschland gekommen und wollte bummeln",
                              "Ich bin aus Deutschland gekommen und wollte bummeln."))
    #expect(LiveCheck.matches("Ich habe zwei, Dateien hinzugefügt.", sentence))   // nor do commas
    #expect(!LiveCheck.matches("Ich habe drei Dateien hinzugefügt.", sentence))   // words do
    #expect(LiveCheck.matches("ich habe zwei dateien hinzugefügt", sentence))     // capitals don't count
    #expect(!LiveCheck.matches("Ich habe zwei Dateien hinzugefugt.", sentence))   // umlaut
}

@Test func writingStatsCompareThisWeekWithTheLast() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    let now = ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z")!
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now)! }
    let records = [
        // This week: 3 lines, 2 right, one Wortstellung mistake practised in 2 tries.
        WritingRecord(date: day(0), correct: true),
        WritingRecord(date: day(-1), correct: true),
        WritingRecord(date: day(-2), correct: false, tags: ["Wortstellung", "2026-11-29"], tries: 2),
        // The week before: 2 lines, both wrong.
        WritingRecord(date: day(-8), correct: false, tags: ["Wortstellung"], tries: 1),
        WritingRecord(date: day(-9), correct: false, tags: ["Kasus"]),
    ]
    let week = WritingStats.summary(records, span: .week, now: now, calendar: calendar)
    #expect(week.lines == 3 && week.correct == 2)
    #expect(week.previousRate == 0)
    #expect(week.averageTries == 2)
    #expect(week.buckets.count == 7)
    #expect(week.buckets.last?.lines == 1)
    #expect(week.buckets.first { $0.lines > 0 && $0.correct == 0 }?.kinds == ["Wortstellung": 1])
    #expect(week.buckets.compactMap(\.averageTries) == [2])
    #expect(week.categories == [.init(name: "Wortstellung", now: 1, before: 1), .init(name: "Kasus", now: 0, before: 1)])

    let all = WritingStats.summary(records, span: .all, now: now, calendar: calendar)
    #expect(all.lines == 5 && all.previousRate == nil)
    #expect(all.buckets.map(\.lines).reduce(0, +) == 5)
    // Ten days of data: still shown day by day.
    #expect(WritingStats.unit(for: .all, records: records, now: now, calendar: calendar) == .day)
}

@Test func conversationPromptsAndReplies() {
    #expect(Conversation.userPrompt([]).contains("Beginne das Gespräch"))
    let turns = [Conversation.Turn(fromAI: true, text: "Was darf es sein?"),
                 Conversation.Turn(fromAI: false, text: "Ich möchte ein Kaffee."),
                 Conversation.Turn(fromAI: false, text: "  ")]
    #expect(Conversation.userPrompt(turns) == "Bisheriges Gespräch:\nDu: Was darf es sein?\nLerner: Ich möchte ein Kaffee.\n\nSchreib jetzt deinen nächsten Beitrag.")
    #expect(Conversation.systemPrompt(topic: "Im Café", role: "Kellner", learn: "Deutsch").contains("Rolle: Kellner"))
    #expect(Conversation.clean("KI: „Gern! Mit Milch?“\n") == "Gern! Mit Milch?")
    #expect(Conversation.clean("Du: Klar.") == "Klar.")
}

@Test func triflesAreNotCorrections() {
    let reply = #"{"korrekt": false, "satz": "Ja, ich habe die Nachrichten gelesen.", "text": "", "tipp": "", "tags": []}"#
    #expect(LiveCheck.parse(reply, original: "ja, ich habe die Nachrichten gelesen", date: "x") == .correct)
    #expect(LiveCheck.onlyTrifles("Ja, ich komme.", "ja, ich komme"))
    #expect(LiveCheck.onlyTrifles("Ja, ich komme.", "ja ich komme"))           // commas don't count
    #expect(LiveCheck.onlyTrifles("Eigentlich wollte ich aufräumen, aber ich habe rumgegammelt.",
                                  "Eigentlich wollte ich aufräumen aber ich habe rumgegammelt"))
    #expect(LiveCheck.onlyTrifles("Wie geht's?", "wie geht's"))
    // A typed hyphen for Claude's dash; hyphens inside words are trifles too.
    #expect(LiveCheck.matches("Das Geschirr - das habe ich zu lange stehen lassen.",
                              "Das Geschirr – das habe ich zu lange stehen lassen."))
    #expect(LiveCheck.matches("Welches KI Modell passt?", "Welches KI-Modell passt?"))
    #expect(!LiveCheck.matches("Welches KI Modelle passt?", "Welches KI-Modell passt?"))
    // Symbols and emoji don't count; numbers and umlauts do.
    #expect(LiveCheck.matches("Das kostet 840 € 😅 (pro Monat)!", "„Das kostet 840 Euro pro Monat“".replacingOccurrences(of: "Euro ", with: "")))
    #expect(!LiveCheck.matches("Das kostet 480 € pro Monat.", "Das kostet 840 € pro Monat."))
    #expect(!LiveCheck.onlyTrifles("Ich finde die Wahlen interessant.", "Ich finde der Wahlen interessant."))
}

@Test func foreignAccentsDontCountButUmlautsDo() {
    #expect(LiveCheck.matches("Pedro Sanchez hat verloren", "Pedro Sánchez hat verloren."))
    #expect(LiveCheck.onlyTrifles("In Spanien hat Pedro Sánchez verloren.", "in Spanien hat Pedro Sanchez verloren"))
    #expect(!LiveCheck.matches("Ich habe es hinzugefugt.", "Ich habe es hinzugefügt."))
    #expect(!LiveCheck.matches("Ich weiss es.", "Ich weiß es."))
}

@Test func practiceSaysWhatIsMissing() {
    let sentence = "Ja, ich weiß nicht genau, wie man das auf Deutsch sagt, aber meistens groove ich ein bisschen mit."
    let missing = LiveCheck.difference("Ja, ich weiß nicht genau, wie man das auf Deutsch sagt, aber meistens groove ich", sentence)
    #expect(missing.missing == ["ein bisschen mit"] && missing.extra.isEmpty && missing.changed.isEmpty)
    let changed = LiveCheck.difference("aber meistens vibe ich ein bisschen mit", "aber meistens groove ich ein bisschen mit.")
    #expect(changed.changed.map { [$0.wrote, $0.should] } == [["vibe", "groove"]])
    let extra = LiveCheck.difference("Das habe ich zu zu lange stehen lassen", "Das habe ich zu lange stehen lassen.")
    #expect(extra.extra == ["zu"] && extra.missing.isEmpty)
}

@Test func strictnessLevels() {
    let sentence = "Ja, ich habe Pedro Sánchez gesehen."
    // Relaxed: only words.
    #expect(LiveCheck.matches("ja ich habe pedro sanchez gesehen", sentence, .relaxed))
    // Normal: capitals (but the first letter) and accents count, punctuation doesn't.
    #expect(LiveCheck.matches("ja ich habe Pedro Sánchez gesehen", sentence, .normal))
    #expect(!LiveCheck.matches("Ja ich habe pedro Sánchez gesehen", sentence, .normal))
    #expect(!LiveCheck.matches("Ja ich habe Pedro Sanchez gesehen", sentence, .normal))
    // Strict: punctuation and the first letter too; spacing, dash and emoji don't.
    #expect(!LiveCheck.matches("Ja ich habe Pedro Sánchez gesehen.", sentence, .strict))
    #expect(!LiveCheck.matches("ja, ich habe Pedro Sánchez gesehen.", sentence, .strict))
    #expect(LiveCheck.matches("Ja , ich habe  Pedro Sánchez gesehen. 😅", sentence, .strict))
    #expect(LiveCheck.matches("Das Geschirr - das bleibt.", "Das Geschirr – das bleibt.", .strict))
    // The hint names the missing comma's word in strict mode.
    let hint = LiveCheck.difference("Ja ich komme.", "Ja, ich komme.", .strict)
    #expect(hint.changed.map { [$0.wrote, $0.should] } == [["Ja", "Ja,"]])
}

@Test func settingsShapeThePrompts() {
    let one = LiveCheck.systemPrompt(learn: "Deutsch", mine: "Englisch", level: "C1", strictness: .strict, gaps: 1)
    #expect(one.contains("C1-Niveau") && one.contains("Höchstens 1 Lücke (c1)") && one.contains("vor allem Kommas"))
    #expect(LiveCheck.systemPrompt(learn: "Deutsch", mine: "Englisch", gaps: 3).contains("(c1, c2, c3)"))
    // Gaps beyond the limit lose their card but stay corrected.
    let reply = #"{"korrekt": false, "satz": "Ich habe es gestern gemacht.", "text": "Ich {{c1::habe::have}} es {{c2::gestern::yesterday}} gemacht.", "tipp": "(1) a (2) b", "tags": []}"#
    if case .corrected(_, let row?)? = LiveCheck.parse(reply, original: "Ich hat es gemacht gestern.", date: "x", maxGaps: 1) {
        #expect(row.cardCount == 1 && !row.backExtra.contains("(2)"))
    } else {
        Issue.record("no row")
    }
    // Strict: a missing comma is a correction.
    let comma = #"{"korrekt": false, "satz": "Ja, ich komme.", "text": "", "tipp": "", "tags": []}"#
    #expect(LiveCheck.parse(comma, original: "Ja ich komme.", date: "x", strictness: .strict) != .correct)
    let talk = Conversation.systemPrompt(topic: "Café", role: nil, learn: "Deutsch", level: "A2", address: .sie)
    #expect(talk.contains("A2-Niveau") && talk.contains("Sieze"))
}

@Test func speechRevealsWholeWords() {
    let text = "Hallo! Was darf es sein?"
    #expect(SpeechTiming.words(text).map(\.end) == [6, 10, 15, 18, 24])
    #expect(SpeechTiming.revealed(text, fraction: 0) == 0)
    #expect(SpeechTiming.revealed(text, fraction: 0.01) == 6)          // the first word as it starts
    #expect(SpeechTiming.revealed(text, fraction: 1) == text.count)
    let half = SpeechTiming.revealed(text, fraction: 0.5)
    #expect(half > 6 && half < 24 && [10, 15, 18].contains(half))
    #expect(SpeechTiming.characters("Grüß 👋 dich", utf16: 7) == 6)
}

@Test func summaryPromptFollowsTheChoice() {
    let prompt = Summary.systemPrompt(kind: .news, length: .long, learn: "Deutsch", level: "A2")
    #expect(prompt.contains("Zeitungsnachricht") && prompt.contains("250 Wörter") && prompt.contains("A2-Niveau"))
    #expect(Summary.Length.short.words < Summary.Length.medium.words)
}

@Test func speakingTaskAndRating() {
    let task = Speaking.parseTask(#"Hier: {"aufgabe": "Die Personalabteilung fragt dich …", "sekunden": 90}"#, fallbackSeconds: 120)
    #expect(task?.task == "Die Personalabteilung fragt dich …" && task?.seconds == 90)
    #expect(Speaking.parseTask(#"{"aufgabe": "x", "sekunden": 5000}"#, fallbackSeconds: 120)?.seconds == 600)
    #expect(Speaking.parseTask(#"{"aufgabe": ""}"#, fallbackSeconds: 120) == nil)
    #expect(Speaking.taskPrompt(learn: "Deutsch", level: "B2", seconds: 60).contains("60 Sekunden"))
    let rating = Speaking.parseRating(#"{"prozent": 49, "niveau": "b1"}"#)
    #expect(rating?.percent == 49 && rating?.level == "B1")
    #expect(Speaking.parseRating(#"{"prozent": 49, "niveau": "D7"}"#) == nil)
    #expect(Speaking.sentences("Ich bin krank. Mein Kind auch! Und dann") == ["Ich bin krank.", "Mein Kind auch!", "Und dann"])
}

@Test func spokenLinesForgiveRecognition() {
    #expect(LiveCheck.systemPrompt(learn: "Deutsch", mine: "Englisch", spoken: true).contains("Spracherkennung"))
    #expect(!LiveCheck.systemPrompt(learn: "Deutsch", mine: "Englisch").contains("Spracherkennung"))
    let user = Speaking.followUpUser(task: "Nachbar", rounds: [("Was war los?", "Party")])
    #expect(user.contains("Du: Was war los?") && user.contains("Lerner: Party"))
    #expect(Speaking.followUpPrompt(learn: "Deutsch", level: "B1", seconds: 90).contains("90 Sekunden"))
}

@Test func spokenPracticeForgivesWhatRecognitionMixesUp() {
    let sentence = "Was mache ich nächstes Mal, damit du nach zehn Uhr schlafen kannst?"
    #expect(LiveCheck.matches("Was machen ich nächste Mal, damit du nach 10:00 Uhr schlafen kannst?", sentence, spoken: true))
    #expect(!LiveCheck.matches("Was machen ich nächste Mal, damit du nach 10:00 Uhr schlafen kannst?", sentence))
    // Close enough as a whole counts; another sentence does not.
    #expect(LiveCheck.matches("Was mache ich nächstes Mal, damit du nach zehn Uhr schläfst?", sentence, spoken: true))
    let difference = LiveCheck.difference("Also beendet wir die Feier früh", "Also beenden wir die Feier früher", spoken: true)
    #expect(!difference.changed.isEmpty)
}

@Test func spokenPracticeForgivesALetterInLongWords() {
    let sentence = "Natürlich, natürlich, bitte klingel, wenn ich dich störe."
    #expect(LiveCheck.matches("Natürlich natürlich bitte klinge, wenn ich dich störe.", sentence, spoken: true))
    #expect(LiveCheck.matches("Natürlich natürlich bitte klingel, wenn ich dir störe.", sentence, spoken: true))
    #expect(LiveCheck.matches("Also beenden wir die Ferien früher", "Also beenden wir die Feier früher", spoken: true))
    #expect(LiveCheck.difference("bitte klinge", "bitte klingel", spoken: true).changed.isEmpty)
}

@Test func spokenPracticeForgivesSplitCompounds() {
    let sentence = "Mein Datenvolumen war aufgebraucht."
    #expect(LiveCheck.matches("Mein Daten Volumen war aufgebraucht.", sentence, spoken: true))
    #expect(LiveCheck.matches("Mein Datavolumen war aufgebracht.", sentence, spoken: true))
    #expect(LiveCheck.matches("Mein Datenvolumen war auf gebraucht.", sentence, spoken: true))
    #expect(LiveCheck.matches("Ich gehe zum Kranken Haus.", "Ich gehe zum Krankenhaus.", spoken: true))
    #expect(LiveCheck.matches("Meine Data Volume war aufgebraucht.", sentence, spoken: true))
    #expect(LiveCheck.matches("Meine Data Volume war aufgebracht.", sentence, spoken: true))
    #expect(LiveCheck.matches("Mein Datenvolumen ist aufgebraucht.", sentence, spoken: true))
    #expect(!LiveCheck.matches("Internet Datei hat abgelaufen.", sentence, spoken: true))
    #expect(!LiveCheck.matches("Ich habe kein Internet mehr.", sentence, spoken: true))
}

@Test func speakingTasksVary() {
    let user = Speaking.taskUser(area: "Bank", avoid: ["Dein Nachbar klingelt …"])
    #expect(user.contains("Bank") && user.contains("- Dein Nachbar klingelt …"))
    #expect(!Speaking.taskUser(area: "Bank", avoid: []).contains("schon"))
    #expect(Speaking.areas.count >= 20)
}

@Test func longTextsAreVoicedSentenceBySentence() {
    let text = "Hallo! Dein Datenvolumen ist aufgebraucht. Was möchtest du jetzt tun?"
    let parts = SpeechTiming.chunks(text)
    #expect(parts.map(\.text) == ["Hallo! Dein Datenvolumen ist aufgebraucht.", "Was möchtest du jetzt tun?"])
    for part in parts {
        let start = text.index(text.startIndex, offsetBy: part.start)
        #expect(text[start...].hasPrefix(part.text))
    }
    #expect(SpeechTiming.chunks("Ja.").map(\.text) == ["Ja."])
}

@Test func correctionsGoIntoTheSubDeckOfTheirRarestMistake() {
    let parent = "Clipout (Korrekturen)"
    let decks = [parent, "\(parent)::01 Verbform", "\(parent)::02 Ausdruck", "\(parent)::08 Kasus", "Clipout"]
    // Two kinds of mistake: the rarer one (higher number) wins.
    #expect(Corrections.subDeck(tags: ["clipout", "Verbform", "Kasus", "2026-12-07"], parent: parent, decks: decks)
            == ("\(parent)::08 Kasus", false))
    #expect(Corrections.subDeck(tags: ["Ausdruck"], parent: parent, decks: decks) == ("\(parent)::02 Ausdruck", false))
    // A kind without a sub-deck yet gets the next number.
    #expect(Corrections.subDeck(tags: ["clipout", "Passiv"], parent: parent, decks: decks) == ("\(parent)::09 Passiv", true))
    // A tag not in the list: "Andere", made the first time, then reused.
    #expect(Corrections.subDeck(tags: ["clipout", "Präposition"], parent: parent, decks: decks) == ("\(parent)::09 Andere", true))
    #expect(Corrections.subDeck(tags: ["clipout"], parent: parent, decks: decks + ["\(parent)::12 Andere"]) == ("\(parent)::12 Andere", false))
    // A deck without sub-decks: the deck itself.
    #expect(Corrections.subDeck(tags: ["Kasus"], parent: parent, decks: [parent]) == (parent, false))
}

@Test func aSwitchedOffGapTakesItsTipAndCategoryAlong() {
    let row = CorrectionRow(text: "Die Idee mit der {{c1::Gruppierung::grouping · nach}} {{c2::ist::is · Position 2}} gut.",
                            backExtra: "Original: Dieser Idee gut sind<br>Tipp: (1) Gruppierung. (2) Verb an Position 2.",
                            sentence: "Die Idee mit der Gruppierung ist gut.", tags: ["Ausdruck", "Wortstellung", "2026-12-07"])
    let without2 = row.withoutGaps([2])
    #expect(without2.tags == ["Ausdruck", "2026-12-07"])
    #expect(without2.backExtra == "Original: Dieser Idee gut sind<br>Tipp: (1) Gruppierung.")
    #expect(row.withoutGaps([1]).tags == ["Wortstellung", "2026-12-07"])
    // The same category for two gaps: it stays while one of them is on.
    let twice = CorrectionRow(text: "{{c1::a}} {{c2::b}}", backExtra: "", sentence: "a b", tags: ["Kasus", "Kasus", "2026-12-07"])
    #expect(twice.withoutGaps([1]).tags == ["Kasus", "2026-12-07"])
    // Not one category per gap: which is which is unknown, all stay.
    let unclear = CorrectionRow(text: "{{c1::a}} {{c2::b}}", backExtra: "", sentence: "a b", tags: ["Kasus", "2026-12-07"])
    #expect(unclear.withoutGaps([1]).tags == ["Kasus", "2026-12-07"])
}

@Test func wiktionaryStylesDoNotEndUpInTheExplanation() {
    let html = #"to come to terms (with) <style data-mw-deduplicate="x">.mw-parser-output .object-usage-tag{font-style:italic}</style><span class="object-usage-tag">[with <i>mit</i> (+ dative)]</span>"#
    #expect(Wiktionary.plainText(html) == "to come to terms (with) [with mit (+ dative)]")
}

@Test func theAIsExplanationComesFirstAndWiktionarySmallBelow() {
    #expect(WordInContext.parse("**„sich mit etwas abfinden = to accept something you don't really like“**\n") ==
            "sich mit etwas abfinden = to accept something you don't really like")
    #expect(WordInContext.parse("- die Niederlage = defeat") == "die Niederlage = defeat")
    #expect(WordInContext.parse("  \n") == nil)
    let e = WordExplanation(word: "abfinden", definitions: ["to satisfy", "to come to terms (with)"],
                            phrase: "sich mit etwas abfinden = to accept something")
    #expect(e.html == "<b>abfinden</b>: sich mit etwas abfinden = to accept something<br><small>Wiktionary: to satisfy; to come to terms (with)</small>")
    #expect(WordExplanation(word: "Haus", definitions: ["house"]).html == "<b>Haus</b>: house")
}

@Test func theAudioSkipsEmojiAndSymbols() {
    #expect(Sentence.spoken("Ja, ich mag Blau 👁️👁️ Ein paar Details fehlen noch, aber es wird.") ==
            "Ja, ich mag Blau Ein paar Details fehlen noch, aber es wird.")
    #expect(Sentence.spoken("Super 👍🏽 ✓ ★ ￼ danke ❤️") == "Super danke")
    // Digits, punctuation, umlauts and currency stay.
    #expect(Sentence.spoken("„Stopp!“ – 3 Äpfel für 5 € (oder #2).") == "„Stopp!“ – 3 Äpfel für 5 € (oder #2).")
    #expect(Sentence.spoken("👀") == "")
}

@Test func theAITranslationComesBackAsOneCleanLine() {
    #expect(SentenceTranslation.parse("„who talk so pompously, all of them“\n") == "who talk so pompously, all of them")
    #expect(SentenceTranslation.parse("```\n**It hurt like hell.**\n```") == "It hurt like hell.")
    #expect(SentenceTranslation.parse("First part.\nSecond part.") == "First part. Second part.")
    #expect(SentenceTranslation.parse(" \n") == nil)
    #expect(SentenceTranslation.systemPrompt(from: "Deutsch", to: "Englisch").contains("von Deutsch nach Englisch"))
}

@Test func theWordCanBeExplainedInSimpleWordsOfTheLanguageYouLearn() {
    let simple = WordInContext.systemPrompt(learn: "Deutsch", mine: "Englisch", simple: true)
    #expect(simple.contains("in einfachem Deutsch"))
    #expect(simple.contains("etwas verlegen = etwas irgendwohin legen"))
    #expect(!simple.contains("auf Englisch"))
    let mine = WordInContext.systemPrompt(learn: "Deutsch", mine: "Englisch")
    #expect(mine.contains("auf Englisch") && !mine.contains("einfachem Deutsch"))
}

@Test func theStreakCountsDaysYouSpokeOrWroteAndSurvivesUntilTonight() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
    cal.firstWeekday = 2
    func day(_ d: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
    // spoke on the 20th and 22nd, wrote on the 21st and 23rd (twice), nothing on the 24th yet
    let s = Streak(spoken: [day(20), day(22)], written: [day(21), day(23), day(23, 18)], calendar: cal)
    #expect(s.current(now: day(24, 9)) == 4)          // today still open: counts up to yesterday
    #expect(s.current(now: day(25, 9)) == 0)          // a whole day missed: broken
    #expect(s.longest == 4)
    #expect(s.day(day(23)) == Streak.Day(spoken: 0, written: 2))
    #expect(s.totalSpoken == 2 && s.totalWritten == 3)
    #expect(s.daysThisWeek(now: day(24, 9)) == 3)     // Mon 21 – Wed 23
    #expect(s.level(day(23)) == 4 && s.level(day(20)) == 2 && s.level(day(24)) == 0)
    let grid = s.grid(weeks: 2, now: day(24, 9))
    #expect(grid.count == 2 && grid[1][0] == cal.startOfDay(for: day(21)))
    #expect(grid[1][3] == cal.startOfDay(for: day(24)) && grid[1][4] == nil)   // no future days
}

@Test func thePracticeLogKeepsItsDaysAndSurvivesSavingAndLoading() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
    func day(_ d: Int, _ h: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
    // started from an existing history, then practised on
    var log = PracticeLog(from: Streak(spoken: [day(22)], written: [day(23)], calendar: cal), calendar: cal)
    log.addSpoken(day(24, 8), calendar: cal)
    log.addWritten(day(24, 23), calendar: cal)
    #expect(log.days["2026-12-24"] == Streak.Day(spoken: 1, written: 1))
    let loaded = try JSONDecoder().decode(PracticeLog.self, from: JSONEncoder().encode(log))
    let s = loaded.streak(calendar: cal)
    #expect(s.current(now: day(24, 12)) == 3)
    #expect(s.totalSpoken == 2 && s.totalWritten == 2)
    // speaking time: kept per day, added once for old recordings, and an old log still loads
    var timed = PracticeLog(days: [:])
    timed.addSpoken(day(24, 8), seconds: 90, calendar: cal)
    timed.addSeconds(30, on: day(24, 20), calendar: cal)
    #expect(timed.streak(calendar: cal).day(day(24)).seconds == 120)
    #expect(timed.streak(calendar: cal).day(day(24)).spoken == 1)
    let old = try JSONDecoder().decode(PracticeLog.self, from: Data(#"{"days":{"2026-12-24":{"spoken":2,"written":1}}}"#.utf8))
    #expect(!old.secondsCounted && old.days["2026-12-24"] == Streak.Day(spoken: 2, written: 1))
}
