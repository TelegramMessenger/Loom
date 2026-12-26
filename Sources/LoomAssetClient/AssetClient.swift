import Foundation
import LoomAssetWire

public protocol LoomAssetWireTransport: AnyObject {
    var recoversItself: Bool { get }
    func start(onDisconnect: @escaping () -> Void)
    func send(_ request: Data, completion: @escaping (Data?) -> Void)
    func invalidate()
}

public extension LoomAssetWireTransport {
    var recoversItself: Bool { false }
}

private final class ClosureAssetWireTransport: LoomAssetWireTransport {
    private let lock = NSLock()
    private var active = true
    private let sender: (Data, @escaping (Data?) -> Void) -> Void

    init(_ sender: @escaping (Data, @escaping (Data?) -> Void) -> Void) {
        self.sender = sender
    }

    func start(onDisconnect: @escaping () -> Void) {}

    func send(_ request: Data, completion: @escaping (Data?) -> Void) {
        guard lock.withLock({ active }) else {
            completion(nil)
            return
        }
        sender(request, completion)
    }

    func invalidate() {
        lock.withLock { active = false }
    }
}

private protocol AssetChannel: AnyObject {
    var recoversItself: Bool { get }
    var invalidatesOnUnavailable: Bool { get }
    func start(onDisconnect: @escaping () -> Void)
    func send(_ input: Data, operation: LoomAssetServiceInterface.Operation,
              limits: LoomAssetValuePayload.Limits?, requestId: UInt64, generation: UInt64,
              completion: @escaping (Result<LoomAssetClient.Payload, LoomAssetClient.Failure>) -> Void)
    func invalidate()
}

private final class WireAssetChannel: AssetChannel {
    private let transport: LoomAssetWireTransport

    init(_ transport: LoomAssetWireTransport) {
        self.transport = transport
    }

    var recoversItself: Bool { transport.recoversItself }
    var invalidatesOnUnavailable: Bool { true }

    func start(onDisconnect: @escaping () -> Void) {
        transport.start(onDisconnect: onDisconnect)
    }

    func send(_ input: Data, operation: LoomAssetServiceInterface.Operation,
              limits: LoomAssetValuePayload.Limits?, requestId: UInt64, generation: UInt64,
              completion: @escaping (Result<LoomAssetClient.Payload, LoomAssetClient.Failure>) -> Void) {
        guard let frame = LoomAssetWireMessage.encodeRequest(input, operation: operation,
                                                             requestId: requestId, generation: generation) else {
            completion(.failure(.malformed))
            return
        }
        transport.send(frame) { responseData in
            guard let responseData else {
                completion(.failure(.unavailable))
                return
            }
            guard let decoded = LoomAssetWireMessage.decodeReply(responseData, expectedOperation: operation,
                                                                 requestId: requestId, generation: generation) else {
                completion(.failure(.invalidReply))
                return
            }
            switch decoded {
            case let .success(.files(files)): completion(.success(.files(files)))
            case let .success(.value(value)): completion(.success(.value(value)))
            case .status(.malformed): completion(.failure(.malformed))
            case .status(.busy): completion(.failure(.busy))
            case .status(.unavailable): completion(.failure(.unavailable))
            case .status(.success): completion(.failure(.invalidReply))
            }
        }
    }

    func invalidate() {
        transport.invalidate()
    }
}

#if canImport(ObjectiveC)
private final class XPCAssetChannel: AssetChannel {
    private let connection: NSXPCConnection

    init(_ connection: NSXPCConnection) {
        self.connection = connection
    }

    var recoversItself: Bool { false }
    var invalidatesOnUnavailable: Bool { false }

    func start(onDisconnect: @escaping () -> Void) {
        connection.remoteObjectInterface = LoomAssetServiceInterface.make()
        connection.invalidationHandler = onDisconnect
        connection.interruptionHandler = onDisconnect
        connection.resume()
    }

    func send(_ input: Data, operation: LoomAssetServiceInterface.Operation,
              limits: LoomAssetValuePayload.Limits?, requestId: UInt64, generation: UInt64,
              completion: @escaping (Result<LoomAssetClient.Payload, LoomAssetClient.Failure>) -> Void) {
        let maximumReply = operation.maxReplyBytes
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in completion(.failure(.unavailable)) })
            as? LoomAssetServiceProtocol else {
            completion(.failure(.unavailable))
            return
        }
        proxy.prepare(input, operation: operation.rawValue) { status, data, files in
            let reply: Result<LoomAssetClient.Payload, LoomAssetClient.Failure>
            do {
                switch (LoomAssetServiceInterface.Status(rawValue: status), data, files) {
                case let (.success?, data?, nil) where (1...maximumReply).contains(data.count):
                    guard let limits else { throw LoomAssetClient.Failure.invalidReply }
                    reply = .success(.value(try LoomAssetValuePayload.decode(data, limits: limits)))
                case let (.success?, nil, records?) where limits == nil:
                    let files = try Self.files(records)
                    try LoomAssetArchivePayload.checkedSize(files)
                    reply = .success(.files(files))
                case (.malformed?, nil, nil): reply = .failure(.malformed)
                case (.busy?, nil, nil): reply = .failure(.busy)
                case (.unavailable?, nil, nil): reply = .failure(.unavailable)
                default: reply = .failure(.invalidReply)
                }
            } catch {
                reply = .failure(.invalidReply)
            }
            completion(reply)
        }
    }

    func invalidate() {
        connection.invalidate()
    }

    private static func files(_ records: NSDictionary) throws -> [String: Data] {
        guard (1...LoomAssetArchivePayload.maximumFiles).contains(records.count) else {
            throw LoomAssetClient.Failure.invalidReply
        }
        var files: [String: Data] = [:]
        files.reserveCapacity(records.count)
        for case let (name as String, file as Data) in records {
            files[name] = file
        }
        guard files.count == records.count else { throw LoomAssetClient.Failure.invalidReply }
        return files
    }
}
#endif

public final class LoomAssetClient {
    private static let sharedLock = NSLock()
    private static var installed: LoomAssetClient?

    public static var shared: LoomAssetClient {
        sharedLock.withLock { installed ?? bundled }
    }

    public static func install(_ client: LoomAssetClient) {
        sharedLock.withLock { installed = client }
    }

    #if canImport(ObjectiveC)
    private static let bundled = LoomAssetClient {
        let services = Bundle.main.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
        let url = services.appendingPathComponent(LoomAssetServiceInterface.bundleName, isDirectory: true)
        guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSXPCConnection(serviceName: bundleID)
    }
    #else
    private static let bundled = LoomAssetClient.wire { nil }
    #endif

    public enum Failure: Error, Equatable {
        case malformed
        case invalidReply
        case unavailable
        case busy
    }

    fileprivate enum Payload {
        case value(LoomAssetValue)
        case files([String: Data])
    }

    private let makeChannel: () -> AssetChannel?
    private let lock = NSLock()
    private var channel: AssetChannel?
    private var generation: UInt64 = 0
    private var nextRequestId: UInt64 = 0
    private var requests = 0
    private var pendingBytes = 0
    private var reconnectAfter = DispatchTime.now()

    private init(makeChannel: @escaping () -> AssetChannel?) {
        self.makeChannel = makeChannel
    }

    public static func wire(_ makeTransport: @escaping () -> LoomAssetWireTransport?) -> LoomAssetClient {
        LoomAssetClient { makeTransport().map(WireAssetChannel.init) }
    }

    public convenience init(sendFrame: @escaping (Data, @escaping (Data?) -> Void) -> Void) {
        self.init { WireAssetChannel(ClosureAssetWireTransport(sendFrame)) }
    }

    #if canImport(ObjectiveC)
    public init(makeConnection: @escaping () -> NSXPCConnection?) {
        makeChannel = { makeConnection().map(XPCAssetChannel.init) }
    }
    #endif

    public func files(_ input: Data, operation: LoomAssetServiceInterface.Operation) throws -> [String: Data] {
        guard operation.valueLimits == nil else { throw Failure.malformed }
        guard case let .files(files) = try request(input, operation: operation) else { throw Failure.invalidReply }
        return files
    }

    public func value(_ input: Data, operation: LoomAssetServiceInterface.Operation) throws -> LoomAssetValue {
        guard let limits = operation.valueLimits else { throw Failure.malformed }
        guard case let .value(value) = try request(input, operation: operation, limits: limits) else { throw Failure.invalidReply }
        return value
    }

    private func request(_ input: Data, operation: LoomAssetServiceInterface.Operation,
                         limits: LoomAssetValuePayload.Limits? = nil) throws -> Payload {
        guard !Thread.isMainThread else { throw Failure.unavailable }
        guard !input.isEmpty, input.count <= operation.maxInputBytes else { throw Failure.malformed }
        let deadline = DispatchTime.now() + operation.totalSeconds
        let reservedBytes = input.count + operation.replyBytes(forInput: input.count)
        let (activeChannel, activeGeneration, requestId) = try reserve(reservedBytes)
        defer { release(reservedBytes) }
        let result = Reply()
        activeChannel.send(input, operation: operation, limits: limits, requestId: requestId,
                           generation: activeGeneration, completion: result.resolve)
        guard let outcome = result.wait(until: deadline) else {
            invalidate(activeChannel, retryDelay: 2)
            throw Failure.unavailable
        }
        if case .failure(.invalidReply) = outcome {
            invalidate(activeChannel, retryDelay: 2)
        } else if case .failure(.unavailable) = outcome, activeChannel.invalidatesOnUnavailable {
            invalidate(activeChannel, retryDelay: 1)
        }
        let payload = try outcome.get()
        guard lock.withLock({ channel === activeChannel && generation == activeGeneration }) else {
            throw Failure.unavailable
        }
        return payload
    }

    private func reserve(_ count: Int) throws -> (AssetChannel, UInt64, UInt64) {
        try lock.withLock {
            guard requests < LoomAssetServiceInterface.maxRequests,
                  count <= LoomAssetServiceInterface.maxPendingBytes - pendingBytes else { throw Failure.busy }
            guard DispatchTime.now() >= reconnectAfter else { throw Failure.unavailable }
            let current: AssetChannel
            if let channel {
                current = channel
            } else {
                guard let created = makeChannel() else { throw Failure.unavailable }
                generation &+= 1
                if generation == 0 { generation = 1 }
                created.start { [weak self, weak created] in
                    if let created { self?.invalidate(created, retryDelay: 1) }
                }
                channel = created
                current = created
            }
            nextRequestId &+= 1
            if nextRequestId == 0 { nextRequestId = 1 }
            requests += 1
            pendingBytes += count
            return (current, generation, nextRequestId)
        }
    }

    private func invalidate(_ disconnected: AssetChannel, retryDelay: TimeInterval) {
        guard !disconnected.recoversItself else { return }
        let shouldInvalidate = lock.withLock { () -> Bool in
            guard channel === disconnected else { return false }
            channel = nil
            reconnectAfter = .now() + retryDelay
            return true
        }
        if shouldInvalidate { disconnected.invalidate() }
    }

    private func release(_ count: Int) {
        lock.withLock {
            requests -= 1
            pendingBytes -= count
        }
    }

    private final class Reply {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var result: Result<Payload, Failure>?

        func resolve(_ outcome: Result<Payload, Failure>) {
            let resolved = lock.withLock { () -> Bool in
                guard result == nil else { return false }
                result = outcome
                return true
            }
            if resolved { semaphore.signal() }
        }

        func wait(until deadline: DispatchTime) -> Result<Payload, Failure>? {
            guard semaphore.wait(timeout: deadline) == .success else { return nil }
            return lock.withLock { result }
        }
    }
}
