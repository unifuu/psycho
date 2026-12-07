import Combine
import Foundation
@preconcurrency import Network

@MainActor
final class LocalConnectorServer: ObservableObject {
    static let port: UInt16 = 45187

    @Published private(set) var endpointURL: URL?
    @Published private(set) var statusMessage = "Agent control is disabled."

    private let accessStore: AgentAccessStore
    private let controlService: AgentControlService
    private var listener: NWListener?
    private var accessObserver: AnyCancellable?
    private var tokenObserver: AnyCancellable?
    private var recentStartResults: [String: CachedStartResult] = [:]

    init(accessStore: AgentAccessStore, controlService: AgentControlService) {
        self.accessStore = accessStore
        self.controlService = controlService
        accessObserver = accessStore.$isEnabled.sink { [weak self] isEnabled in
            Task { @MainActor in
                isEnabled ? self?.start() : self?.stop()
            }
        }
        tokenObserver = accessStore.$tokenGeneration.dropFirst().sink { [weak self] _ in
            Task { @MainActor in
                self?.recentStartResults.removeAll()
            }
        }
        if accessStore.isEnabled {
            start()
        }
    }

    func start() {
        guard listener == nil else { return }
        guard accessStore.isEnabled else {
            stop()
            return
        }

        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(
                host: .ipv4(IPv4Address("127.0.0.1")!),
                port: NWEndpoint.Port(rawValue: Self.port)!
            )
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                Task { @MainActor in
                    self?.receiveRequest(on: connection)
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    self?.update(for: state)
                }
            }
            self.listener = listener
            statusMessage = "Starting the local connector…"
            listener.start(queue: .main)
        } catch {
            endpointURL = nil
            statusMessage = "Psycho could not start its local connector: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        recentStartResults.removeAll()
        endpointURL = nil
        statusMessage = accessStore.isEnabled
            ? "The local connector is unavailable."
            : "Agent control is disabled."
    }

    private func update(for state: NWListener.State) {
        switch state {
        case .ready:
            endpointURL = URL(string: "http://127.0.0.1:\(Self.port)")
            statusMessage = "Local connector ready on 127.0.0.1:\(Self.port)."
        case .failed(let error):
            listener?.cancel()
            listener = nil
            endpointURL = nil
            statusMessage = "Psycho could not start its local connector: \(error.localizedDescription)"
        case .cancelled:
            endpointURL = nil
        default:
            break
        }
    }

    private func receiveRequest(on connection: NWConnection, bufferedData: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, error in
            Task { @MainActor in
                guard let self else { return }
                var combinedData = bufferedData
                if let data {
                    combinedData.append(data)
                }

                if let request = HTTPRequest(data: combinedData) {
                    self.handle(request, on: connection)
                } else if combinedData.count >= 65_536 {
                    self.send(.plain(status: 413, text: "Request body is too large."), on: connection)
                } else if let error {
                    self.send(.plain(status: 400, text: "Invalid request: \(error.localizedDescription)"), on: connection)
                } else {
                    self.receiveRequest(on: connection, bufferedData: combinedData)
                }
            }
        }
    }

    private func handle(_ request: HTTPRequest, on connection: NWConnection) {
        if request.method == "GET", request.path == "/" {
            send(.json(status: 200, data: ConnectorSpecification.statusData), on: connection)
            return
        }

        if request.method == "GET", request.path == "/openapi.json" {
            send(.json(status: 200, data: ConnectorSpecification.openAPIData), on: connection)
            return
        }

        if request.path == "/mcp", !ConnectorRequestValidation.acceptsMCPOrigin(request.headers) {
            send(.plain(status: 403, text: "Origin headers are not accepted by Psycho's local MCP endpoint."), on: connection)
            return
        }

        guard accessStore.isEnabled else {
            send(.controlResult(.failure("agent_control_disabled", "Agent control is disabled in Psycho."), status: 403), on: connection)
            return
        }
        guard isAuthorized(request) else {
            send(.plain(status: 401, text: "A valid bearer token is required.", headers: ["WWW-Authenticate": "Bearer"]), on: connection)
            return
        }

        switch (request.method, request.path) {
        case ("GET", "/v1/modes"):
            send(.controlResult(controlService.listModes()), on: connection)
        case ("GET", "/v1/session"):
            send(.controlResult(controlService.sessionStatus()), on: connection)
        case ("POST", "/v1/sessions"):
            handleStartSession(request, on: connection)
        case ("POST", "/mcp"):
            handleMCP(request, on: connection)
        case ("GET", "/mcp"):
            send(.plain(status: 405, text: "Psycho does not provide an MCP event stream.", headers: ["Allow": "POST"]), on: connection)
        default:
            send(.plain(status: 404, text: "No connector endpoint matches this request."), on: connection)
        }
    }

    private func handleStartSession(_ request: HTTPRequest, on connection: NWConnection) {
        guard let payload = try? JSONDecoder().decode(StartSessionRequest.self, from: request.body),
              let modeID = UUID(uuidString: payload.modeID)
        else {
            send(.controlResult(.failure("invalid_request", "Provide a valid mode_id and duration_minutes."), status: 400), on: connection)
            return
        }
        let result = startSession(
            modeID: modeID,
            durationMinutes: payload.durationMinutes,
            idempotencyKey: request.headers["idempotency-key"]
        )
        send(.controlResult(result), on: connection)
    }

    private func handleMCP(_ request: HTTPRequest, on connection: NWConnection) {
        guard let message = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
              let method = message["method"] as? String
        else {
            let response = mcpError(id: nil, code: -32700, message: "Invalid JSON-RPC request.")
            guard let data = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]) else {
                send(.plain(status: 500, text: "Psycho could not encode its MCP response."), on: connection)
                return
            }
            send(.json(status: 400, data: data), on: connection)
            return
        }

        let requestID = message["id"]
        let response: [String: Any]
        switch method {
        case "initialize":
            guard let parameters = message["params"] as? [String: Any],
                  let requestedVersion = parameters["protocolVersion"] as? String,
                  ConnectorRequestValidation.isSupportedMCPVersion(requestedVersion)
            else {
                let invalidVersion = mcpError(
                    id: requestID,
                    code: -32602,
                    message: "Psycho supports MCP protocol version \(ConnectorRequestValidation.mcpProtocolVersion)."
                )
                sendMCPResponse(invalidVersion, status: 400, on: connection)
                return
            }
            response = mcpSuccess(id: requestID, result: [
                "protocolVersion": ConnectorRequestValidation.mcpProtocolVersion,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "psycho", "version": "0.1.0"]
            ])
        case "notifications/initialized":
            guard request.headers["mcp-protocol-version"] == ConnectorRequestValidation.mcpProtocolVersion else {
                sendMCPProtocolVersionError(id: requestID, on: connection)
                return
            }
            send(.empty(status: 202), on: connection)
            return
        case "ping":
            guard request.headers["mcp-protocol-version"] == ConnectorRequestValidation.mcpProtocolVersion else {
                sendMCPProtocolVersionError(id: requestID, on: connection)
                return
            }
            response = mcpSuccess(id: requestID, result: [:])
        case "tools/list":
            guard request.headers["mcp-protocol-version"] == ConnectorRequestValidation.mcpProtocolVersion else {
                sendMCPProtocolVersionError(id: requestID, on: connection)
                return
            }
            response = mcpSuccess(id: requestID, result: ["tools": ConnectorSpecification.mcpTools])
        case "tools/call":
            guard request.headers["mcp-protocol-version"] == ConnectorRequestValidation.mcpProtocolVersion else {
                sendMCPProtocolVersionError(id: requestID, on: connection)
                return
            }
            response = handleMCPToolCall(message, id: requestID)
        default:
            response = mcpError(id: requestID, code: -32601, message: "Unsupported MCP method: \(method).")
        }

        sendMCPResponse(response, status: 200, on: connection)
    }

    private func handleMCPToolCall(_ message: [String: Any], id: Any?) -> [String: Any] {
        guard let parameters = message["params"] as? [String: Any],
              let toolName = parameters["name"] as? String
        else {
            return mcpError(id: id, code: -32602, message: "A tool name is required.")
        }

        let result: AgentControlResult
        switch toolName {
        case "psycho_list_modes":
            result = controlService.listModes()
        case "psycho_get_session_status":
            result = controlService.sessionStatus()
        case "psycho_start_session":
            let arguments = parameters["arguments"] as? [String: Any]
            guard let modeIDValue = arguments?["mode_id"] as? String,
                  let modeID = UUID(uuidString: modeIDValue),
                  let duration = ConnectorRequestValidation.integer(arguments?["duration_minutes"])
            else {
                return mcpToolResult(id: id, result: .failure("invalid_request", "Provide a valid mode_id and duration_minutes."))
            }
            result = startSession(
                modeID: modeID,
                durationMinutes: duration,
                idempotencyKey: arguments?["request_id"] as? String
            )
        default:
            return mcpError(id: id, code: -32602, message: "Unknown Psycho tool: \(toolName).")
        }
        return mcpToolResult(id: id, result: result)
    }

    private func startSession(modeID: UUID, durationMinutes: Int, idempotencyKey: String?) -> AgentControlResult {
        pruneExpiredStartResults()
        guard let idempotencyKey = normalizedIdempotencyKey(idempotencyKey) else {
            return controlService.startSession(modeID: modeID, durationMinutes: durationMinutes)
        }
        if let cached = recentStartResults[idempotencyKey] {
            guard cached.modeID == modeID, cached.durationMinutes == durationMinutes else {
                return .failure("idempotency_key_reused", "This idempotency key was already used for a different start request.")
            }
            return cached.result
        }

        let result = controlService.startSession(modeID: modeID, durationMinutes: durationMinutes)
        if result.success {
            recentStartResults[idempotencyKey] = CachedStartResult(
                createdAt: Date(),
                modeID: modeID,
                durationMinutes: durationMinutes,
                result: result
            )
        }
        return result
    }

    private func normalizedIdempotencyKey(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value.utf8.count <= 128
        else { return nil }
        return value
    }

    private func pruneExpiredStartResults() {
        let expirationDate = Date().addingTimeInterval(-24 * 60 * 60)
        recentStartResults = recentStartResults.filter { $0.value.createdAt >= expirationDate }
    }

    private func mcpToolResult(id: Any?, result: AgentControlResult) -> [String: Any] {
        let data = (try? JSONEncoder().encode(result)) ?? Data("{}".utf8)
        let object = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        let text = String(data: data, encoding: .utf8) ?? "{}"
        return mcpSuccess(id: id, result: [
            "content": [["type": "text", "text": text]],
            "structuredContent": object,
            "isError": !result.success
        ])
    }

    private func mcpSuccess(id: Any?, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
    }

    private func mcpError(id: Any?, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "error": ["code": code, "message": message]
        ]
    }

    private func sendMCPProtocolVersionError(id: Any?, on connection: NWConnection) {
        let response = mcpError(
            id: id,
            code: -32600,
            message: "MCP-Protocol-Version must be \(ConnectorRequestValidation.mcpProtocolVersion)."
        )
        sendMCPResponse(response, status: 400, on: connection)
    }

    private func sendMCPResponse(_ response: [String: Any], status: Int, on connection: NWConnection) {
        guard let data = try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]) else {
            send(.plain(status: 500, text: "Psycho could not encode its MCP response."), on: connection)
            return
        }
        send(.json(status: status, data: data), on: connection)
    }

    private func isAuthorized(_ request: HTTPRequest) -> Bool {
        guard let expected = accessStore.connectorToken(),
              let presented = ConnectorRequestValidation.bearerToken(request.headers)
        else { return false }
        return secureEquals(presented, expected)
    }

    private func secureEquals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = UInt(left.count ^ right.count)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let leftByte = index < left.count ? left[index] : 0
            let rightByte = index < right.count ? right[index] : 0
            difference |= UInt(leftByte ^ rightByte)
        }
        return difference == 0
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection) {
        let responseData = response.serializedData
        connection.send(content: responseData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

private struct StartSessionRequest: Decodable {
    let modeID: String
    let durationMinutes: Int

    enum CodingKeys: String, CodingKey {
        case modeID = "mode_id"
        case durationMinutes = "duration_minutes"
    }
}

private struct CachedStartResult {
    let createdAt: Date
    let modeID: UUID
    let durationMinutes: Int
    let result: AgentControlResult
}

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    init?(data: Data) {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: delimiter) else { return nil }
        let headerData = data[..<headerRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let headerLines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = headerLines.first else { return nil }
        let requestParts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard requestParts.count == 3 else { return nil }

        method = String(requestParts[0]).uppercased()
        let requestTarget = String(requestParts[1])
        guard let components = URLComponents(string: "http://localhost\(requestTarget)") else { return nil }
        path = components.path

        var parsedHeaders: [String: String] = [:]
        for line in headerLines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let name = line[..<separator].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
            parsedHeaders[name] = value
        }
        headers = parsedHeaders

        let contentLength = Int(parsedHeaders["content-length"] ?? "0") ?? 0
        guard contentLength >= 0, contentLength <= 65_536 else { return nil }
        let bodyStart = headerRange.upperBound
        guard bodyStart <= data.count, contentLength <= data.count - bodyStart else { return nil }
        body = data.subdata(in: bodyStart..<(bodyStart + contentLength))
    }
}

private struct HTTPResponse {
    let status: Int
    let contentType: String?
    let body: Data
    let headers: [String: String]

    static func empty(status: Int) -> HTTPResponse {
        HTTPResponse(status: status, contentType: nil, body: Data(), headers: [:])
    }

    static func plain(status: Int, text: String, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, contentType: "text/plain; charset=utf-8", body: Data(text.utf8), headers: headers)
    }

    static func json(status: Int, data: Data) -> HTTPResponse {
        HTTPResponse(status: status, contentType: "application/json", body: data, headers: [:])
    }

    static func controlResult(_ result: AgentControlResult, status: Int? = nil) -> HTTPResponse {
        let resolvedStatus = status ?? (result.success ? 200 : statusCode(for: result.error?.code))
        let data = (try? JSONEncoder().encode(result)) ?? Data("{}".utf8)
        return .json(status: resolvedStatus, data: data)
    }

    var serializedData: Data {
        var lines = ["HTTP/1.1 \(status) \(reasonPhrase)", "Connection: close", "Content-Length: \(body.count)"]
        if let contentType {
            lines.append("Content-Type: \(contentType)")
        }
        for (name, value) in headers {
            lines.append("\(name): \(value)")
        }
        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(body)
        return data
    }

    private static func statusCode(for errorCode: String?) -> Int {
        switch errorCode {
        case "agent_control_disabled": return 403
        case "mode_not_found": return 404
        case "session_active": return 409
        case "invalid_duration": return 422
        default: return 400
        }
    }

    private var reasonPhrase: String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Content"
        default: return "Internal Server Error"
        }
    }
}

enum ConnectorRequestValidation {
    static let mcpProtocolVersion = "2025-06-18"

    static func acceptsMCPOrigin(_ headers: [String: String]) -> Bool {
        headers["origin"] == nil
    }

    static func bearerToken(_ headers: [String: String]) -> String? {
        guard let header = headers["authorization"], header.hasPrefix("Bearer ") else { return nil }
        let token = String(header.dropFirst("Bearer ".count))
        return token.isEmpty ? nil : token
    }

    static func isSupportedMCPVersion(_ value: String) -> Bool {
        value == mcpProtocolVersion
    }

    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        let integer = number.intValue
        guard number.doubleValue == Double(integer) else { return nil }
        return integer
    }
}

@MainActor
enum ConnectorSpecification {
    static let statusData: Data = {
        let document: [String: String] = [
            "service": "Psycho Local Connector",
            "status": "ready",
            "openapi": "/openapi.json",
            "mcp": "/mcp",
            "authentication": "Bearer token required for protected endpoints."
        ]
        return (try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }()

    static let openAPIData: Data = {
        let document: [String: Any] = [
            "openapi": "3.1.0",
            "info": [
                "title": "Psycho Agent Control API",
                "version": "0.1.0",
                "description": "A local-only, user-authorized API for starting a Psycho focus session."
            ],
            "servers": [["url": "/", "description": "Use the origin that served this OpenAPI document."]],
            "components": [
                "securitySchemes": [
                    "bearerAuth": ["type": "http", "scheme": "bearer", "bearerFormat": "Psycho connector token"]
                ],
                "schemas": [
                    "Mode": [
                        "type": "object",
                        "required": ["id", "name"],
                        "properties": [
                            "id": ["type": "string", "format": "uuid"],
                            "name": ["type": "string"]
                        ]
                    ],
                    "SessionStatus": [
                        "type": "object",
                        "required": ["isActive", "remainingSeconds", "restrictionsPaused"],
                        "properties": [
                            "isActive": ["type": "boolean"],
                            "activeModeID": ["type": ["string", "null"], "format": "uuid"],
                            "activeModeName": ["type": ["string", "null"]],
                            "remainingSeconds": ["type": "integer", "minimum": 0],
                            "restrictionsPaused": ["type": "boolean"]
                        ]
                    ],
                    "Error": [
                        "type": "object",
                        "required": ["code", "message"],
                        "properties": [
                            "code": ["type": "string"],
                            "message": ["type": "string"]
                        ]
                    ],
                    "ModesResponse": [
                        "type": "object",
                        "required": ["success", "modes"],
                        "properties": [
                            "success": ["type": "boolean"],
                            "modes": ["type": "array", "items": ["$ref": "#/components/schemas/Mode"]]
                        ]
                    ],
                    "SessionResponse": [
                        "type": "object",
                        "required": ["success", "session"],
                        "properties": [
                            "success": ["type": "boolean"],
                            "message": ["type": ["string", "null"]],
                            "session": ["$ref": "#/components/schemas/SessionStatus"]
                        ]
                    ],
                    "ErrorResponse": [
                        "type": "object",
                        "required": ["success", "error"],
                        "properties": [
                            "success": ["type": "boolean"],
                            "error": ["$ref": "#/components/schemas/Error"]
                        ]
                    ]
                ]
            ],
            "security": [["bearerAuth": []]],
            "paths": [
                "/v1/modes": [
                    "get": [
                        "operationId": "psychoListModes",
                        "summary": "List focus modes",
                        "description": "Read-only. Returns mode IDs and names only.",
                        "responses": [
                            "200": jsonResponseSchema("Available modes", "#/components/schemas/ModesResponse"),
                            "401": jsonResponseSchema("Bearer token is missing or invalid.", "#/components/schemas/ErrorResponse")
                        ]
                    ]
                ],
                "/v1/session": [
                    "get": [
                        "operationId": "psychoGetSessionStatus",
                        "summary": "Get focus-session status",
                        "description": "Read-only. Does not return Calendar data or application allowlists.",
                        "responses": [
                            "200": jsonResponseSchema("Current session state", "#/components/schemas/SessionResponse"),
                            "401": jsonResponseSchema("Bearer token is missing or invalid.", "#/components/schemas/ErrorResponse")
                        ]
                    ]
                ],
                "/v1/sessions": [
                    "post": [
                        "operationId": "psychoStartSession",
                        "summary": "Start a focus session",
                        "description": "Sensitive write. Starts a configured mode for 5 to 720 minutes. Requires user approval for every use.",
                        "requestBody": [
                            "required": true,
                            "content": ["application/json": ["schema": [
                                "type": "object",
                                "required": ["mode_id", "duration_minutes"],
                                "properties": [
                                    "mode_id": ["type": "string", "format": "uuid"],
                                    "duration_minutes": ["type": "integer", "minimum": 5, "maximum": 720]
                                ]
                            ]]]
                        ],
                        "parameters": [[
                            "name": "Idempotency-Key",
                            "in": "header",
                            "required": false,
                            "description": "A caller-generated key. Repeating a successful request with this key returns the original result for 24 hours.",
                            "schema": ["type": "string", "maxLength": 128]
                        ]],
                        "responses": [
                            "200": jsonResponseSchema("Session started", "#/components/schemas/SessionResponse"),
                            "400": jsonResponseSchema("Invalid request.", "#/components/schemas/ErrorResponse"),
                            "401": jsonResponseSchema("Bearer token is missing or invalid.", "#/components/schemas/ErrorResponse"),
                            "403": jsonResponseSchema("Agent control is disabled.", "#/components/schemas/ErrorResponse"),
                            "404": jsonResponseSchema("The requested mode does not exist.", "#/components/schemas/ErrorResponse"),
                            "409": jsonResponseSchema("A focus session is already active.", "#/components/schemas/ErrorResponse"),
                            "422": jsonResponseSchema("Duration is outside the allowed range.", "#/components/schemas/ErrorResponse")
                        ]
                    ]
                ]
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }()

    static let mcpTools: [[String: Any]] = [
        [
            "name": "psycho_list_modes",
            "description": "List Psycho focus mode IDs and names. This is read-only and does not reveal allowlisted apps or Calendar data.",
            "inputSchema": ["type": "object", "properties": [:]],
            "annotations": ["readOnlyHint": true, "destructiveHint": false, "idempotentHint": true]
        ],
        [
            "name": "psycho_get_session_status",
            "description": "Get the current Psycho focus-session state. This is read-only.",
            "inputSchema": ["type": "object", "properties": [:]],
            "annotations": ["readOnlyHint": true, "destructiveHint": false, "idempotentHint": true]
        ],
        [
            "name": "psycho_start_session",
            "description": "Sensitive write: start an inactive Psycho focus session for a configured mode. Ask the user to approve the exact mode and duration before calling.",
            "inputSchema": [
                "type": "object",
                "required": ["mode_id", "duration_minutes"],
                "properties": [
                    "mode_id": ["type": "string", "format": "uuid", "description": "ID returned by psycho_list_modes."],
                    "duration_minutes": ["type": "integer", "minimum": AgentControlService.minimumDurationMinutes, "maximum": AgentControlService.maximumDurationMinutes],
                    "request_id": ["type": "string", "maxLength": 128, "description": "Optional caller-generated idempotency key for a retry." ]
                ]
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false]
        ]
    ]

    private static func jsonResponseSchema(_ description: String, _ reference: String) -> [String: Any] {
        [
            "description": description,
            "content": [
                "application/json": [
                    "schema": ["$ref": reference]
                ]
            ]
        ]
    }
}
