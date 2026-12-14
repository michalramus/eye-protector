import Foundation
import Testing

@testable import AnkiCore

@Test("notesInfo requests the note and decodes its fields ordered by order")
func notesInfoDecodes() async throws {
    let reply = """
    {"result":[{"noteId":55,"modelName":"Basic","tags":[],"fields":{\
    "Back":{"value":"<i>b</i>","order":1},"Front":{"value":"f","order":0}}}],"error":null}
    """
    let transport = FakeTransport(replies: [makeReply(reply)])
    let client = AnkiConnectClient(transport: transport)

    let note = try await client.fetchNote(noteId: 55)

    #expect(note == AnkiNote(noteId: 55, modelName: "Basic", fields: [
        AnkiNoteField(name: "Front", value: "f"), AnkiNoteField(name: "Back", value: "<i>b</i>"),
    ]))
    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "notesInfo")
    #expect(request["version"] as? Int == 6)
    #expect((request["params"] as? [String: Any])?["notes"] as? [Int] == [55])
}

@Test("notesInfo for a missing note is an invalid response")
func notesInfoMissingNote() async {
    let client = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(#"{"result":[{}],"error":null}"#)]))
    await #expect(throws: AnkiError.invalidResponse) { try await client.fetchNote(noteId: 1) }
}

@Test("updateNoteFields sends the note id and the given fields")
func updateNoteFieldsRequest() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":null,"error":null}"#)])
    let client = AnkiConnectClient(transport: transport)

    try await client.updateNoteFields(noteId: 55, fields: ["Front": "new <b>x</b>"])

    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "updateNoteFields")
    let note = (request["params"] as? [String: Any])?["note"] as? [String: Any]
    #expect(note?["id"] as? Int == 55)
    #expect(note?["fields"] as? [String: String] == ["Front": "new <b>x</b>"])
    #expect(transport.requestTimeouts == [AnkiConnectClient.writeTimeout])
}

@Test("updateNoteFields surfaces an Anki error")
func updateNoteFieldsError() async {
    let client = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(#"{"result":null,"error":"note was not found"}"#)]))
    await #expect(throws: AnkiError.anki("note was not found")) {
        try await client.updateNoteFields(noteId: 1, fields: ["A": "b"])
    }
}
