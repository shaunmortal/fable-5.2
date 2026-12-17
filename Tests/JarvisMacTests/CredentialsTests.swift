import Testing
import JarvisCore
@testable import JarvisMac

struct CredentialsTests {
    private static let key = "sk-ant-api03-" + String(repeating: "a", count: 24)

    @Test(arguments: ["ANTHROPIC_API_KEY=\(key)\n", "CEREBRAS_API_KEY=csk-1\nexport ANTHROPIC_API_KEY = \"\(key)\"  # mine", "ANTHROPIC_API_KEY='\(key)'\r\nA=1"])
    func findsTheKeyInAnEnvFile(_ text: String) throws {
        #expect(try Credentials.key(inEnvFile: text) == Self.key)
    }

    @Test(arguments: ["", "ANTHROPIC_API_KEY=\n", "ANTHROPIC_API_KEY=\nCEREBRAS_API_KEY=csk-1\n", "# ANTHROPIC_API_KEY=\(key)", "MY_ANTHROPIC_API_KEY=\(key)"])
    func anEnvFileWithoutTheKeyLeavesTheOtherSignIns(_ text: String) throws {
        #expect(try Credentials.key(inEnvFile: text) == nil)
    }

    @Test func eachServiceFindsItsOwnKey() {
        let text = "ANTHROPIC_API_KEY=\(Self.key)\nCEREBRAS_API_KEY=csk-1\n"
        #expect(Credentials.value(of: "CEREBRAS_API_KEY", inEnvFile: text) == "csk-1")
        #expect(Credentials.value(of: "API_KEY", inEnvFile: text) == nil)
    }

    @Test func aWrongKeyIsReportedWithoutShowingIt() {
        let error = #expect(throws: HandsError.self) { try Credentials.key(inEnvFile: "ANTHROPIC_API_KEY=csk-wrong-one") }
        #expect(error?.description.contains(".env") == true)
        #expect(error?.description.contains("csk-wrong-one") == false)
    }
}
