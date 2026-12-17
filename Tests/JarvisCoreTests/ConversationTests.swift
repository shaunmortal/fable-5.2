import Foundation
import Testing
@testable import JarvisCore

@Suite struct ConversationTests {
    private let config = RequestConfig(system: "You are Jarvis.", tools: [["type": "computer_toolset_20260801"]])
    private func message(_ words: String) -> Data {
        JSON.object(["role": "user", "content": [text(words)]]).encoded()
    }
    private let reply: JSON = ["role": "assistant", "content": [["type": "text", "text": "ok"]]]

    private func body(_ conversation: Conversation, _ message: Data) throws -> JSON {
        try JSON.parse(conversation.request(config, sending: message).body)
    }

    @Test func eachBrainAsksForItsOwnModelAndThinking() throws {
        func sent(_ brain: Brain) throws -> JSON {
            try JSON.parse(Conversation().request(RequestConfig(system: "s", tools: [], brain: brain), sending: message("hi")).body)
        }
        let quick = try sent(.quick), deep = try sent(.deep), deepAndFast = try sent(.deepAndFast), light = try sent(.light)
        // Haiku has no server-side fallback: the field would only keep a refusal, and a list of models is refused.
        #expect(light["model"] == "claude-haiku-5-5" && light["fallbacks"] == nil && light["thinking"] == nil && light["speed"] == nil)
        #expect(light["output_config"]?["effort"] == "low")
        #expect(!Conversation().request(RequestConfig(system: "s", tools: [], brain: .light), sending: message("hi")).betas
            .contains("server-side-fallback-2026-07-01"))
        #expect(deep["fallbacks"] == "default")
        #expect(quick["model"] == "claude-sonnet-5-5")
        // The only way to switch thinking off on this model, and it is refused above effort "high".
        #expect(quick["thinking"] == ["type": "between_tools"])
        #expect(quick["output_config"]?["effort"] == "low")
        #expect(quick["speed"] == nil)
        #expect(deep["model"] == "claude-opus-5-5" && deep["thinking"] == nil && deep["speed"] == nil)
        #expect(deepAndFast["model"] == "claude-opus-5-5" && deepAndFast["thinking"] == nil && deepAndFast["speed"] == "fast")
        // The warm-up fills the cache for exactly what follows.
        let warmUp = try JSON.parse(RequestConfig(system: "s", tools: [], brain: .quick).warmUpBody())
        #expect(warmUp["model"] == "claude-sonnet-5-5" && warmUp["thinking"] == ["type": "between_tools"])
    }

    @Test func choicesSavedBeforeKeepTheirMeaning() {
        #expect(Brain(rawValue: "standard") == .deep)
        #expect(Brain(rawValue: "fastest") == .deepAndFast)
    }

    @Test func firstRequestCarriesEverythingAndOpensAThread() throws {
        let request = Conversation().request(config, sending: message("hi"))
        let body = try JSON.parse(request.body)
        #expect(body["model"] == "claude-opus-5-5")
        #expect(body["stream"] == true)
        #expect(body["output_config"]?["effort"] == "low")
        #expect(body["system"]?[0]?["text"] == "You are Jarvis.")
        #expect(body["system"]?[0]?["cache_control"]?["type"] == "ephemeral")
        #expect(body["cache_control"]?["type"] == "ephemeral")
        #expect(body["tools"]?.array?.count == 1)
        #expect(body["thread"] == ["type": "create"])
        #expect(body["fallbacks"] == "default")
        #expect(body["speed"] == nil)
        #expect(request.betas == ["message-threads-2026-08-12", "server-side-fallback-2026-07-01"])
    }

    @Test func laterRequestsSendOnlyWhatIsNew() throws {
        var conversation = Conversation()
        conversation.commit(user: message("hi"), assistant: reply, id: "msg_1")
        let next = try body(conversation, message("and now?"))
        #expect(next["messages"]?.array?.count == 1)
        #expect(next["system"] == nil)
        #expect(next["tools"] == nil)
        #expect(next["thread"] == ["type": "continue", "previous_message_id": "msg_1"])
    }

    @Test func aLostThreadIsReplayedInFullFromTheLocalCopy() throws {
        var conversation = Conversation()
        conversation.commit(user: message("hi"), assistant: reply, id: "msg_1")
        let answer1 = conversation.recover(from: "thread_not_found")
        #expect(answer1)
        let replay = try body(conversation, message("next"))
        #expect(replay["messages"]?.array?.count == 3)
        #expect(replay["messages"]?[1] == reply)
        #expect(replay["system"] != nil)
        #expect(replay["thread"] == ["type": "create"])
    }

    @Test func threadsAreGivenUpWhenTheyCannotWork() throws {
        var conversation = Conversation()
        let answer2 = conversation.recover(from: "thread_unsupported_request")
        #expect(answer2)
        let request = conversation.request(config, sending: message("hi"))
        #expect(try JSON.parse(request.body)["thread"] == nil)
        #expect(request.betas == ["server-side-fallback-2026-07-01"])
    }

    @Test func losingTheThreadAgainRightAfterAReplayStopsUsingThreads() throws {
        var conversation = Conversation()
        conversation.commit(user: message("a"), assistant: reply, id: "msg_1")
        let answer3 = conversation.recover(from: "thread_not_found")
        #expect(answer3)
        conversation.commit(user: message("b"), assistant: reply, id: "msg_2")
        let answer4 = conversation.recover(from: "thread_not_found")
        #expect(answer4)
        #expect(try body(conversation, message("c"))["thread"] == nil)
    }

    @Test func threadErrorsWithoutAThreadAreNotTriedForever() {
        var conversation = Conversation()
        let first = conversation.recover(from: "thread_not_found")
        let second = conversation.recover(from: "thread_not_found")
        #expect(first)
        #expect(!second)
    }

    @Test func otherErrorsAreNotAThreadProblem() {
        var conversation = Conversation()
        let answer5 = conversation.recover(from: nil)
        #expect(!answer5)
        let answer6 = conversation.recover(from: "something_else")
        #expect(!answer6)
    }

    @Test func anInterruptedReplyIsNeverContinuedOnItsThread() throws {
        var conversation = Conversation()
        conversation.commit(user: message("hi"), assistant: reply, id: nil)
        #expect(try body(conversation, message("next"))["messages"]?.array?.count == 3)
    }

    @Test func historyOnlyEverGrowsByteForByte() throws {
        var conversation = Conversation()
        _ = conversation.recover(from: "thread_unsupported_request")
        conversation.commit(user: message("one"), assistant: reply, id: "1")
        let second = conversation.request(config, sending: message("two")).body
        conversation.commit(user: message("two"), assistant: reply, id: "2")
        let third = conversation.request(config, sending: message("three")).body
        // Everything before the end of the second request's message list is repeated exactly.
        let shared = String(decoding: second, as: UTF8.self).components(separatedBy: #"],"cache_control""#)[0]
        #expect(String(decoding: third, as: UTF8.self).hasPrefix(shared))
    }

    @Test func fastSpeedIsSentOnlyWhenAsked() throws {
        let fast = RequestConfig(system: "s", tools: [], fast: true)
        let body = try JSON.parse(Conversation().request(fast, sending: message("hi")).body)
        #expect(body["speed"] == "fast")
    }

    @Test func warmUpMatchesRealTrafficButAsksForNothing() throws {
        let body = try JSON.parse(config.warmUpBody())
        #expect(body["max_tokens"] == 0)
        #expect(body["stream"] == nil)
        #expect(body["cache_control"] == nil)
        #expect(body["output_config"]?["effort"] == "low")
        #expect(body["system"]?[0]?["cache_control"]?["type"] == "ephemeral")
        #expect(body["tools"] == config.tools)
    }

    @Test func countsImagesSoLongConversationsCanStartFresh() {
        var conversation = Conversation()
        let image: JSON = ["role": "user", "content": [["type": "image", "source": ["type": "base64", "data": "AA"]]]]
        conversation.commit(user: image.encoded(), assistant: reply, id: "1", images: 1)
        #expect(conversation.imageCount == 1)
    }
}
