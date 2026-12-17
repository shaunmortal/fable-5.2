import Foundation
import Testing
@testable import JarvisCore

@Suite struct JSONTests {
    @Test func sameValueAlwaysBecomesTheSameBytes() throws {
        let first = try JSON.parse(Data(#"{"b":1,"a":[true,null,"x/y"]}"#.utf8))
        let second: JSON = ["a": [true, nil, "x/y"], "b": 1]
        #expect(first == second)
        #expect(String(decoding: first.encoded(), as: UTF8.self) == #"{"a":[true,null,"x/y"],"b":1}"#)
        #expect(first.encoded() == second.encoded())
    }

    @Test func keepsBooleansApartFromNumbers() throws {
        let value = try JSON.parse(Data(#"{"yes":true,"one":1}"#.utf8))
        #expect(value["yes"]?.bool == true)
        #expect(value["yes"]?.double == nil)
        #expect(value["one"]?.int == 1)
        #expect(value["one"]?.bool == nil)
    }

    @Test func numbersThatJSONCannotHoldBecomeNull() {
        #expect(JSON.array([.number(.nan), .number(.infinity)]).encoded() == Data("[null,null]".utf8))
    }
}

@Suite struct StreamTests {
    private func assemble(_ blocks: [JSON], finished: Bool = true) throws -> (MessageAssembler, [MessageAssembler.Change]) {
        var assembler = MessageAssembler()
        var changes: [MessageAssembler.Change] = []
        for chunk in MockClaude.Reply.message("msg_1", blocks, finished: finished).chunks {
            for line in chunk.split(separator: "\n") {
                guard let event = try StreamEvent(line: String(line)) else { continue }
                if let change = assembler.apply(event) { changes.append(change) }
            }
        }
        return (assembler, changes)
    }

    @Test func rebuildsTextThinkingAndToolBlocksUnchanged() throws {
        let blocks: [JSON] = [
            ["type": "thinking", "thinking": "", "signature": "sig=="],
            text("Opening Chrome"),
            computer("t1", "left_click", ["coordinate": [10, 20]]),
        ]
        let (assembler, changes) = try assemble(blocks)
        #expect(assembler.message == ["role": "assistant", "content": .array(blocks)])
        #expect(assembler.id == "msg_1")
        #expect(assembler.stopReason == "tool_use")
        #expect(assembler.isComplete)
        #expect(changes.contains(.text("Opening Chrome")))
        #expect(changes.contains(.tool(ToolUse(id: "t1", name: "left_click", toolset: "computer",
                                               input: ["coordinate": [10, 20]]))))
    }

    @Test func textArrivesGrowingWhileItStreams() throws {
        let (_, changes) = try assemble([text("Hello")])
        #expect(changes == [.text("He"), .text("Hello")])
    }

    @Test func brokenToolInputIsMarkedInsteadOfGuessed() throws {
        let broken: JSON = ["type": "tool_use", "id": "t1", "name": "open", "input": [:], "raw": #"{"target": "Chr"#]
        let (assembler, changes) = try assemble([broken])
        guard case .tool(let use)? = changes.last else { Issue.record("no tool call"); return }
        #expect(use.input["INVALID_JSON"]?.string == #"{"target": "Chr"#)
        #expect(throws: ActionError.self) { try Action(use) }
        #expect(assembler.message?["content"]?[0]?["input"]?["INVALID_JSON"] != nil)
    }

    @Test func aDroppedStreamKeepsOnlyFinishedBlocks() throws {
        var assembler = MessageAssembler()
        let chunks = MockClaude.Reply.message("m", [computer("t1", "screenshot"), text("half written")]).chunks
        for chunk in chunks.prefix(chunks.count - 4) {
            for line in chunk.split(separator: "\n") {
                if let event = try StreamEvent(line: String(line)) { _ = assembler.apply(event) }
            }
        }
        #expect(!assembler.isComplete)
        #expect(assembler.message?["content"]?.array?.count == 1)
    }

    @Test func serverErrorsInsideTheStreamAreThrown() {
        let line = #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
        #expect(throws: APIError.self) { try StreamEvent(line: line) }
    }

    @Test func linesThatAreNotDataAreSkipped() throws {
        #expect(try StreamEvent(line: "event: ping") == nil)
        #expect(try StreamEvent(line: #"data: {"type":"ping"}"#) == nil)
    }
}
