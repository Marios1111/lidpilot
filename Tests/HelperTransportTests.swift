import Foundation
import Testing
import LidPilotCore
@testable import LidPilotRuntime

private enum XPCTransportCallbackTestFailure: Error, Equatable, Sendable {
    case disconnected
}

struct HelperTransportTests {
    @Test func helperMetadataMatchesTheWireProtocol() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Config/Helper-Info.plist"))
        let info = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(info["LidPilotProtocolVersion"] as? String == String(WireRequest.protocolVersion))
    }

    @Test func everyLeaseActivationRequiresTheCurrentBuildButCleanupRemainsAvailable() {
        let gated = WireOperation.allCases.filter(\.requiresCurrentHelperBuild)
        #expect(gated == [.acquire, .renew, .replace])
    }

    @Test func onlyExactProductionAndDevelopmentPairsResolve() throws {
        guard let production = HelperIdentity.configuration(
            appIdentifier: HelperIdentity.appID,
            helperIdentifier: HelperIdentity.helperID
        ), let development = HelperIdentity.configuration(
            appIdentifier: HelperIdentity.developmentAppID,
            helperIdentifier: HelperIdentity.developmentHelperID
        ) else {
            Issue.record("a supported LidPilot identity pair did not resolve")
            return
        }

        #expect(production.isProduction)
        #expect(production.appIdentifier == "com.lidpilot.app")
        #expect(production.helperIdentifier == "com.lidpilot.app.helper")
        #expect(production.serviceIdentifier == "com.lidpilot.app.helper")
        #expect(production.daemonLabel == "com.lidpilot.app.helper")
        #expect(production.daemonPlistName == "com.lidpilot.app.helper.plist")
        #expect(production.userStateDirectoryName == "LidPilot")
        #expect(production.recoveryDirectory == "/Library/Application Support/LidPilot")
        #expect(production.commandFenceDirectory == "/Library/Application Support/LidPilot")
        #expect(development.appIdentifier == "com.lidpilot.app.dev")
        #expect(development.helperIdentifier == "com.lidpilot.app.dev.helper")
        #expect(development.serviceIdentifier == "com.lidpilot.app.dev.helper")
        #expect(development.daemonLabel == "com.lidpilot.app.dev.helper")
        #expect(development.daemonPlistName == "com.lidpilot.app.dev.helper.plist")
        #expect(development.userStateDirectoryName == "LidPilot Development")
        #expect(development.recoveryDirectory == "/Library/Application Support/LidPilot Development")
        #expect(development.commandFenceDirectory == production.commandFenceDirectory)
        #expect(!development.isProduction)
    }

    @Test func mismatchedAndUnknownIdentitiesFailClosed() {
        #expect(HelperIdentity.configuration(appIdentifier: "other.app", helperIdentifier: HelperIdentity.helperID) == nil)
        #expect(HelperIdentity.configuration(appIdentifier: HelperIdentity.appID, helperIdentifier: HelperIdentity.developmentHelperID) == nil)
        #expect(HelperIdentity.configuration(appIdentifier: HelperIdentity.developmentAppID, helperIdentifier: HelperIdentity.helperID) == nil)
        #expect(HelperIdentity.configuration(appIdentifier: nil, helperIdentifier: HelperIdentity.helperID) == nil)
        #expect(HelperIdentity.configuration(appIdentifier: HelperIdentity.appID, helperIdentifier: nil) == nil)
    }

    @Test func signingRequirementsRemainPairedAndRejectInvalidTeams() throws {
        guard let production = HelperIdentity.configuration(
            appIdentifier: HelperIdentity.appID,
            helperIdentifier: HelperIdentity.helperID
        ), let development = HelperIdentity.configuration(
            appIdentifier: HelperIdentity.developmentAppID,
            helperIdentifier: HelperIdentity.developmentHelperID
        ) else {
            Issue.record("a supported LidPilot identity pair did not resolve")
            return
        }

        let productionAppRequirement = try HelperIdentity.applicationRequirement(for: production, team: "ABCDEFGHIJ")
        let developmentAppRequirement = try HelperIdentity.applicationRequirement(for: development, team: "ABCDEFGHIJ")
        let productionHelperRequirement = try HelperIdentity.helperRequirement(for: production, team: "ABCDEFGHIJ")
        let developmentHelperRequirement = try HelperIdentity.helperRequirement(for: development, team: "ABCDEFGHIJ")
        #expect(productionAppRequirement.contains("identifier \"com.lidpilot.app\""))
        #expect(developmentAppRequirement.contains("identifier \"com.lidpilot.app.dev\""))
        #expect(productionHelperRequirement.contains("identifier \"com.lidpilot.app.helper\""))
        #expect(developmentHelperRequirement.contains("identifier \"com.lidpilot.app.dev.helper\""))
        #expect(productionHelperRequirement.contains("certificate leaf[subject.OU] = \"ABCDEFGHIJ\""))
        #expect(throws: (any Error).self) {
            try HelperIdentity.applicationRequirement(for: production, team: "\" or true")
        }
    }

    @MainActor @Test func remoteObjectErrorCallbackResumesFromDetachedExecutor() async {
        let expected = XPCTransportCallbackTestFailure.disconnected
        do {
            let _: Data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                let once = ReplyOnce(continuation)
                once.scheduleTimeout()
                let handler = XPCTransportCallbacks.remoteErrorHandler(for: once)
                Task.detached(priority: .utility) { handler(expected) }
            }
            Issue.record("the remote error callback returned a reply")
        } catch {
            #expect((error as? XPCTransportCallbackTestFailure) == expected)
        }
    }

    @MainActor @Test(arguments: [false, true])
    func completedReplyReleasesItsTimeoutEvenWhenItArrivesImmediately(_ immediate: Bool) async throws {
        weak var observed: ReplyOnce?
        let value: Data = try await withCheckedThrowingContinuation { continuation in
            let once = ReplyOnce(continuation)
            observed = once
            if !immediate { once.scheduleTimeout() }
            XPCTransportCallbacks.replyHandler(for: once)(Data([1]))
            if immediate { once.scheduleTimeout() }
            // A late second callback cannot resume the continuation again.
            XPCTransportCallbacks.timeoutHandler(for: once)()
        }
        #expect(value == Data([1]))
        for _ in 0..<100 where observed != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(observed == nil)
    }

    @MainActor @Test func droppedCallbacksStillTimeOutAndReleaseTheContinuation() async throws {
        weak var observed: ReplyOnce?
        do {
            let _: Data = try await withCheckedThrowingContinuation { continuation in
                let once = ReplyOnce(continuation)
                observed = once
                once.scheduleTimeout(after: .milliseconds(10))
            }
            Issue.record("A missing XPC reply was treated as successful.")
        } catch {
            #expect(error as? RuntimeFailure == .unavailable("The helper did not reply in time."))
        }
        for _ in 0..<100 where observed != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(observed == nil)
    }

}

struct HelperAdmissionTests {
    @Test func blockedRequestCannotAccumulateClientBacklog() {
        let admission = HelperAdmission()
        #expect(admission.begin())
        for _ in 0..<1000 { #expect(!admission.begin()) }
        admission.end()
        #expect(admission.begin())
        admission.end()
    }

    @Test func errorsRemainBoundedTypedWireReplies() throws {
        for code in [WireFailureCode.busy, .invalidRequest, .unauthorized, .unavailable] {
            let reply = WireReply(helperBuild: "1", message: "Request rejected.", failureCode: code)
            let data = try reply.encoded()
            let decoded = try WireReply.decode(data)
            #expect(decoded.failureCode == code && !decoded.success && decoded.flag == .unknown)
        }
    }
}
